# One scheduler entry, plus the per-lease watcher, cover lost enqueues and workers.
class Captain::Copilot::RecoverRunsJob < ApplicationJob
  queue_as :scheduled_jobs

  STALE_AFTER = 5.minutes

  def perform
    recover_reviews
    CopilotRun::Turn.finished.where("context ->> 'usage_state' = ?", 'reserved').find_each do |run|
      Captain::Copilot::RunUsage.new(run).reconcile!
    end
    CopilotRun::Turn.claimable.where(updated_at: ...STALE_AFTER.ago)
                    .where('lease_until IS NULL OR lease_until < ?', Time.current).find_each do |run|
      Captain::Copilot::TurnJob.perform_later(run.id) unless run.behind_earlier_turn?
    end
  end

  private

  def recover_reviews
    CopilotRun::Review.unfinished.where(updated_at: ...30.minutes.ago).find_each do |review|
      review.turn.with_lock do
        if review.turn.finished?
          review.stop
        else
          review.take_back_reviews!
          Captain::Copilot::ReviewJob.perform_later(review.id)
        end
      end
    end
    CopilotRun::Turn.awaiting_background_run.where(updated_at: ...STALE_AFTER.ago).find_each do |turn|
      turn.tool_calls.includes(:background_run).each do |call|
        turn.resume_with(call, call.background_run.summary) if call.background_run&.finished?
      end
    end
  end
end
