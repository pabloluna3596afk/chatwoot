# Shares the authenticated approval, expiry, superseding and stop lifecycle with actions.
# The canonical query lives in context; no model-supplied approval flag is accepted.
class CopilotRun::Analytics < CopilotRun::Action
  def execution_job
    Captain::Copilot::AnalyticsJob
  end

  def summary
    { run_id: id, status: status, error: error, decision_reason: context['decision_reason'],
      extra_units: Captain::Copilot::Aggregation::Attributes::EXTRA_UNITS }.merge(context.fetch('result', {}).symbolize_keys)
  end

  def remaining_ids
    context.key?('result') ? [] : [id]
  end

  private

  def targets_present; end

  def action_name_present
    errors.add(:query, :blank) unless context['query'].is_a?(Hash)
  end

  def card_progress
    { finished: finished?, stopped: context['stopped'].present?, done: remaining_ids.empty? ? 1 : 0, total: 1,
      applied: remaining_ids.empty? ? 1 : 0, not_changed: finished? && remaining_ids.any? ? 1 : 0, not_changed_targets: [] }
  end
end
