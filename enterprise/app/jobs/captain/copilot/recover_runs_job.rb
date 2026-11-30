# One scheduler entry, plus the per-lease watcher, cover lost enqueues and workers.
class Captain::Copilot::RecoverRunsJob < ApplicationJob
  queue_as :scheduled_jobs

  STALE_AFTER = 5.minutes

  def perform
    CopilotRun::Turn.finished.where("context ->> 'usage_state' = ?", 'reserved').find_each do |run|
      Captain::Copilot::RunUsage.new(run).reconcile!
    end
    CopilotRun::Turn.claimable.where(updated_at: ...STALE_AFTER.ago)
                    .where('lease_until IS NULL OR lease_until < ?', Time.current).find_each do |run|
      Captain::Copilot::TurnJob.perform_later(run.id) unless run.behind_earlier_turn?
    end
  end
end
