class Captain::Copilot::ReviewJob < ApplicationJob
  self.enqueue_after_transaction_commit = true
  include Captain::Copilot::BackgroundRunJob
  include Captain::Copilot::ConversationAccess

  # Screening makes up to 25 model calls in a row, so it runs on low with Captain's other long jobs instead of holding the
  # workers that handle incoming messages.
  queue_as :low

  RUN_CLASS = CopilotRun::Review
  # Bound the queued conversation jobs. Provider calls within a turn serialize with stop; separate turns can run in parallel.
  PARALLEL_REVIEWS = 5

  private

  # Screens a batch, then hands up to PARALLEL_REVIEWS of the conversations that passed to their own
  # Captain::Copilot::ReviewConversationJob. The last of those jobs queues this one
  # again for the next round. The card shows up before screening, which is the longest wait here.
  def process_batch(run, token)
    conversations = run.turn.with_lock do
      return if run.turn.finished?

      prepare_batch(run, token)
    end
    return unless conversations

    conversations = Captain::Copilot::ScreeningService.new(run, token).screen(conversations)
    run.turn.with_lock do
      return if run.turn.finished?

      run.with_lease(token) { run.publish_progress }
      return continue_or_finalize(run, token) if conversations.empty?

      start_reviews(run, token, conversations.first(PARALLEL_REVIEWS).map(&:id))
    end
  end

  def prepare_batch(run, token)
    # A review stops at its turn limit; continue_review raises it when the agent asks for the next batch.
    if run.left_this_turn <= 0 || run.remaining_ids.empty?
      finalize(run, token)
      return
    end

    # Checked before each batch with work left, so a review that runs out of credits or is switched off ends instead of
    # looping, and one that finished every conversation still completes.
    run.ensure_can_continue!

    run.with_lease(token) { run.publish_progress }
    accessible_batch(run, token)
  end

  def accessible_batch(run, token)
    ids = run.remaining_ids.first([BATCH_SIZE, run.left_this_turn].min)
    found = accessible_conversations(account: run.account, user: run.user).where(id: ids).index_by(&:id)
    run.with_lease(token) { (ids - found.keys).each { |id| run.record_failure(id, 'Conversation is no longer accessible') } }
    # In the saved order, newest first, so a run that stops partway has reviewed the newest conversations.
    ids.filter_map { |id| found[id] }
  end

  # The run is released before the jobs are queued, so the first one to finish finds it reviewing.
  def start_reviews(run, token, conversation_ids)
    run.with_lease(token) do
      run.update!(context: run.context.merge('pending_ids' => conversation_ids, 'batch_token' => SecureRandom.uuid))
      run.release!(:reviewing)
    end
    conversation_ids.each do |conversation_id|
      Captain::Copilot::ReviewConversationJob.perform_later(run.id, conversation_id, run.context.fetch('batch_token'))
    end
  end

  def incomplete?(run)
    run.findings.failed.exists? || run.selection_truncated? || run.source_run.source_incomplete?
  end
end
