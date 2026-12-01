class Captain::Copilot::AnalyticsJob < ApplicationJob
  include Captain::Copilot::BackgroundRunJob

  RUN_CLASS = CopilotRun::Analytics
  queue_as :default

  private

  def process_batch(run, token)
    run.turn.with_lock do
      run.with_lease(token) do
        Captain::Copilot::RunUsage.new(run).with_analytics_charge! do
          result = Captain::Copilot::AttributeAnalytics.new(run, tool_call: run.copilot_tool_call, token: token)
                                                       .execute(run.context.fetch('query'))
          run.update!(context: run.context.merge('result' => result))
        end
        finalize(run, token)
      end
    end
  rescue ArgumentError, ActiveRecord::RecordNotFound, ActiveRecord::StatementInvalid, Captain::Copilot::LimitExceededError => e
    # Rollback restores the database, but Rails can retain dirty lease/result attributes in memory.
    finalize(run.reload, token, error: e.message.truncate(255))
  end

  def incomplete?(_run)
    false
  end
end
