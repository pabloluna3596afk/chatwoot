class Captain::Conversation::ResponseBuilderJob < ApplicationJob # rubocop:disable Metrics/ClassLength
  include Captain::Conversation::V1ActionClassifier
  include Captain::Conversation::V1FalsePromiseHandler
  include Captain::Conversation::V2LifecycleEvents
  include Captain::Conversation::DecisionRecording
  include Captain::Conversation::MessageBuilder
  include Captain::Conversation::ResponseLifecycleLogging
  include Captain::Conversation::ResponseBuilderMessageGuard
  include Captain::Conversation::ReplyUsage
  include Captain::Conversation::TurnContext
  include Captain::Conversation::TurnExecution

  around_perform :with_turn_execution_lock

  MAX_MESSAGE_LENGTH = 10_000
  MAX_GENERATION_ATTEMPTS = 3
  GENERATION_RETRY_WAITS = [5.seconds, 20.seconds].freeze
  MAX_ATTEMPT_SECONDS_FOR_RETRY = 45

  # Keep the retry boundary around the existing eligibility gates and guaranteed cleanup.
  # rubocop:disable Metrics/CyclomaticComplexity, Metrics/MethodLength, Metrics/PerceivedComplexity
  def perform(conversation, assistant, responding_to_message_id = nil)
    Captain::Assistant::TransientErrors.reset!(conversation.id)
    @attempt_started_at = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    prepare_response_context(conversation, assistant, responding_to_message_id)

    pending = conversation_pending?
    return log_human_assignee if @observed_assignee_id.present?
    return log_non_pending unless pending

    return unless assignment_boundary_passes?

    return log_pre_generation_discard if newer_customer_message_arrived?

    process_pending_response
  rescue Captain::Conversation::TransientGenerationError => e
    retry_generation(e) || handle_error(e)
  rescue StandardError => e
    return if Captain::Assistant::TransientErrors.retryable?(e, conversation.id) &&
              retry_generation(Captain::Conversation::TransientGenerationError.new(error_action_reason(e)))

    handle_error(e)
  ensure
    begin
      release_reply_usage!
    ensure
      begin
        trigger_typing_event(:off) if @typing_started
      ensure
        Current.executed_by = nil
      end
    end
  end
  # rubocop:enable Metrics/CyclomaticComplexity, Metrics/MethodLength, Metrics/PerceivedComplexity

  private

  # Returns true when another attempt was scheduled.
  def retry_generation(error)
    return false if executions >= MAX_GENERATION_ATTEMPTS
    return false if slow_attempt?

    wait = GENERATION_RETRY_WAITS.fetch(executions - 1)
    Rails.logger.info(
      "[CAPTAIN][ResponseLifecycle] event=generation_retry attempt=#{executions} wait=#{wait.to_i} reason=#{error.reason} " \
      "conversation_id=#{@conversation.id} responding_to_message_id=#{@responding_to_message_id}"
    )
    retry_job(wait: wait)
    true
  end

  # A slow failure means timeouts: retrying would keep the customer waiting for minutes.
  def slow_attempt?
    seconds = Process.clock_gettime(Process::CLOCK_MONOTONIC) - @attempt_started_at
    return false if seconds <= MAX_ATTEMPT_SECONDS_FOR_RETRY

    Rails.logger.info(
      "[CAPTAIN][ResponseLifecycle] event=generation_retry_skipped cause=slow_attempt seconds=#{seconds.round} " \
      "conversation_id=#{@conversation.id} responding_to_message_id=#{@responding_to_message_id}"
    )
    true
  end

  def trigger_typing_event(status)
    event = if status == :on
              Events::Types::CONVERSATION_TYPING_ON
            else
              Events::Types::CONVERSATION_TYPING_OFF
            end
    Rails.configuration.dispatcher.dispatch(
      event, Time.zone.now, conversation: @conversation, user: @assistant, is_private: false
    )
    @typing_started = status == :on
  end

  def process_pending_response
    trigger_typing_event(:on)
    Current.executed_by = @assistant
    return process_reply_limit if @assistant.reply_limit_reached?(@conversation)
    return if Captain::Conversation::LoopGuard.new(@conversation, @assistant).perform(@responding_to_message_id)
    return process_usage_exhausted unless reserve_reply_usage!
    return generate_and_process_response unless captain_v2_enabled?

    generate_response_with_v2
  end

  delegate :account, :inbox, to: :@conversation

  def generate_and_process_response
    message_history = collect_previous_messages
    @response = with_reply_usage(feature: 'assistant') do
      Captain::Llm::AssistantChatService.new(
        assistant: @assistant, conversation: @conversation, message_id: @responding_to_message_id
      ).generate_response(message_history: message_history)
    end
    classify_v1_response_action(message_history) if conversation_pending?
    repair_v1_false_promise_response(message_history) if conversation_pending?
    process_response
  end

  def generate_response_with_v2
    runner_service = v2_runner_service
    message_history = Captain::Conversation::MessageHistoryBuilderService.new(conversation: @conversation).perform
    Llm::UsageContext.with(
      account: account,
      bucket: :captain_responses,
      feature: 'captain_reply',
      reservation_id: @reply_reservation_id,
      context: { conversation_id: @conversation.id, message_id: @responding_to_message_id },
      usage_group_id: (@ai_usage_group_id ||= SecureRandom.uuid)
    ) do
      @response = runner_service.generate_response(message_history: message_history)
    end
    @run_result = runner_service.last_run_result
    raise Captain::Conversation::TransientGenerationError, @response['error_reason'] if @response['error_transient']

    @v2_handoff_tool_completed = runner_service.handoff_completed?
    return process_response if v2_handoff_tool_completed?
    return if runner_service.response_discarded? || newer_customer_message_arrived?

    process_response
  end

  def v2_runner_service
    run_options = Captain::Assistant::AgentRunnerService::RunOptions.new(
      responding_to_message_id: @responding_to_message_id, captain_turn: @captain_turn
    )
    Captain::Assistant::AgentRunnerService.new(assistant: @assistant, conversation: @conversation, run_options: run_options)
  end

  def process_response
    # The V2 runner rescues its own generation errors and signals them via an error
    # response instead of raising, so the failure event must be emitted here — the
    # top-level handle_error path only sees exceptions raised outside the runner.
    record_v2_response_failure(@response['error_reason']) if v2_generation_errored?

    if v2_handoff_tool_fired?
      process_v2_handoff_response
    elsif v1_handoff_requested?
      process_v1_handoff_request
    elsif conversation_pending?
      process_standard_response
    end
  end

  # The assistant has said all it may in this conversation: one goodbye (its handoff message) and the team takes over.
  def process_reply_limit
    @response = { 'action_source' => 'reply_limit', 'action_reason' => 'max_replies_per_conversation' }
    process_v1_handoff(source: 'reply_limit', reason_category: 'policy_restriction', note_key: 'handoff_reply_limit')
    Captain::ConversationEvents.handed_off(
      conversation: @conversation, assistant: @assistant, source: Captain::ConversationEvents::Sources::REPLY_LIMIT,
      reason_category: :policy_restriction, at: Time.current
    )
  end

  def process_v1_handoff_request
    # V1 only signals via the response string — no state has been touched yet. If
    # the conversation isn't pending anymore, a human took over mid-run; bail out
    # rather than posting a stale handoff message on top of their reply.
    return unless conversation_pending?

    if v2_generation_errored?
      process_v1_handoff(source: 'generation_failure', reason_category: 'tool_failure', note_key: 'handoff_generation_failure')
      record_v2_failure_handoff(source: Captain::ConversationEvents::Sources::GENERATION_FAILURE)
    else
      process_v1_handoff
    end
  end

  def process_standard_response
    message = nil
    ActiveRecord::Base.transaction do
      delivery_conversation = Conversation.lock.find(@conversation.id)
      next unless deliverable_turn?(delivery_conversation)

      message = create_messages
      record_reply_decision(message)
      Captain::Conversation::LoopGuard.new(@conversation, @assistant).record(message, @response)
      record_completion_signal(message)
      finish_reply_usage!
      complete_turn!(delivery_conversation, message)
    end
    return unless message

    @reply_reservation_id = nil
    if executions > 1
      Rails.logger.info("[CAPTAIN][ResponseLifecycle] event=generation_retry_recovered attempts=#{executions} conversation_id=#{@conversation.id}")
    end
    session = capture_assistant_session(result_message: message, credits_consumed: 1.0)
    attach_decision_session(session)
    record_v2_response_completed(message) if captain_v2_enabled?
  end

  # A generation that was already running must not deliver over a loop review or a human takeover.
  def deliverable_turn?(delivery_conversation)
    turn_authorized?(delivery_conversation) && !(captain_v2_enabled? && newer_customer_message_arrived?) &&
      !Captain::Conversation::LoopGuard.new(delivery_conversation, @assistant).detected?
  end

  def record_completion_signal(message)
    return unless captain_v2_enabled? && message.additional_attributes.key?(Captain::Assistant::ResponseParts::MESSAGE_ATTRIBUTE_KEY)

    Captain::Conversation::CompletionSignal.new(@conversation, @assistant).record(
      message: message, response: @response, incoming_id: @responding_to_message_id
    )
  end

  def process_v2_handoff_response
    # Captain V1 infers completion from status. Captain V2 uses the completion
    # marker set inside the locked handoff.
    if captain_v2_enabled?
      return unless v2_handoff_tool_completed? || conversation_pending?

      v2_handoff_tool_completed? ? process_v2_handoff : process_v1_handoff(reason_category: 'tool_failure')
      record_v2_failure_handoff(source: Captain::ConversationEvents::Sources::TOOL) unless v2_handoff_tool_completed?
    else
      conversation_pending? ? process_v1_handoff : process_v2_handoff
    end

    capture_assistant_session(result_message: @handoff_message, credits_consumed: 0.0)
  end

  def v1_handoff_requested?
    legacy_v1_handoff_token? || classifier_v1_handoff_requested?
  end

  def classifier_v1_handoff_requested?
    @response['action'] == 'handoff'
  end

  def legacy_v1_handoff_token?
    @response['response'] == 'conversation_handoff'
  end

  def v2_handoff_tool_fired? = @response['handoff_tool_called']
  def v2_handoff_tool_completed? = @v2_handoff_tool_completed == true

  def process_v1_handoff(source: 'tool', reason_category: 'unknown', note_key: 'handoff_without_reason')
    @conversation.reload.with_lock do
      next unless turn_authorized?(@conversation)

      perform_v1_handoff_response(source: source, reason_category: reason_category, note_key: note_key)
    end
  end

  def perform_v1_handoff_response(source:, reason_category:, note_key:)
    I18n.with_locale(@assistant.account.locale) do
      Rails.logger.info(
        "[CAPTAIN][ResponseBuilderJob] V1 handoff requested for account=#{account.id} conversation=#{@conversation.display_id} " \
        "source=#{@response&.dig('action_source') || 'legacy'} reason=#{@response&.dig('action_reason')}"
      )
      # The authority lock defers delivery callbacks until after the transition.
      # Start a fresh human reply timer and keep the bot callback from clearing it.
      create_handoff_message
      if @handoff_message&.outgoing?
        @handoff_message.preserve_waiting_since = true
        @conversation.update!(waiting_since: nil)
      end
      @conversation.class.transaction { perform_v1_handoff(source: source, reason_category: reason_category, note_key: note_key) }
    end
  end

  def perform_v1_handoff(source:, reason_category:, note_key:)
    routing = Captain::HandoffRouter.new(conversation: @conversation, assistant: @assistant).plan
    @conversation.bot_handoff!(routing: routing)
    return report_v1_handoff_not_executed if conversation_pending?

    create_recorded_handoff_note(routing, source, reason_category, note_key)
  end

  def process_v2_handoff
    # HandoffTool already completed the transition and created its note. Customer delivery happens here.
    @conversation.reload
    I18n.with_locale(@assistant.account.locale) do
      create_handoff_message
    end
  end

  def create_handoff_message
    reply = Captain::Conversation::HandoffReply.new(@conversation, @assistant, fallback: I18n.t('conversations.captain.handoff'))
    reply.perform
    @handoff_message = reply.message
  end

  # Capture runs outside the delivery transaction and never raises (the service
  # swallows its own failures): a session-logging bug must never roll back the
  # customer reply or trigger the top-level handle_error handoff on top of it.
  def capture_assistant_session(result_message:, credits_consumed:)
    Captain::Assistant::SessionCaptureService.new(assistant: @assistant, conversation: @conversation, run_result: @run_result,
                                                  result_message: result_message, credits_consumed: credits_consumed).capture
  end

  def handle_error(error)
    log_error(error) unless error.is_a?(Captain::Conversation::TransientGenerationError)
    if error.is_a?(Captain::Conversation::TransientGenerationError)
      Rails.logger.info("[CAPTAIN][ResponseLifecycle] event=generation_retry_exhausted attempts=#{executions} conversation_id=#{@conversation.id}")
    end
    @response ||= {}
    @response['action_source'] ||= 'error'
    @response['action_reason'] ||= error_action_reason(error)
    record_v2_response_failure(error_action_reason(error)) if captain_v2_enabled?
    process_error_handoff
    true
  end

  def process_error_handoff
    return unless conversation_pending?
    return if captain_v2_enabled? && newer_customer_message_arrived?

    # A rolled-back new message remains in the association target and would be
    # autosaved by the handoff's conversation update unless we discard it.
    @conversation.messages.reset if @reply_reservation_id
    process_v1_handoff(source: 'generation_failure', reason_category: 'tool_failure', note_key: 'handoff_generation_failure')
    record_v2_failure_handoff(source: Captain::ConversationEvents::Sources::GENERATION_FAILURE) if captain_v2_enabled?
  end

  def log_error(error)
    ChatwootExceptionTracker.new(error, account: account).capture_exception
  end

  def error_action_reason(error)
    return error.reason if error.is_a?(Captain::Conversation::TransientGenerationError)

    error.class.name.underscore.tr('/', '_')
  end

  def captain_v2_enabled?
    account.feature_enabled?('captain_integration_v2')
  end

  def report_v1_handoff_not_executed
    error = StandardError.new("Captain V1 handoff requested but conversation #{@conversation.display_id} is still pending")
    ChatwootExceptionTracker.new(error, account: account).capture_exception
    Rails.logger.error(
      "[CAPTAIN][ResponseBuilderJob] V1 handoff requested but not executed for account=#{account.id} " \
      "conversation=#{@conversation.display_id}"
    )
  end
end
