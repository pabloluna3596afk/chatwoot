module Enterprise::Conversation
  attr_accessor :captain_activity_reason, :captain_activity_reason_type, :captain_decision_key,
                :captain_control_event, :captain_control_decision_key, :captain_control_source

  def self.prepended(base)
    base.has_many :captain_decisions, class_name: 'Captain::Decision', dependent: :delete_all
    base.before_update :rotate_captain_assignment_version
    base.before_update :cancel_completion_signal
    base.before_update { self.captain_control_decision_key = nil }
    base.after_update :record_captain_control_transition
    base.after_create :create_captain_skip_activity
    base.after_update :create_captain_skip_activity, if: :saved_change_to_status?
  end

  def record_captain_skip(assistant, result)
    @captain_skip_assistant = assistant
    self.additional_attributes = additional_attributes.merge('captain_skip_reason' => result.slice(:reason, :condition))
  end

  def list_of_keys
    super + %w[sla_policy_id]
  end

  # Surface call lifecycle changes to the FE: writes to additional_attributes
  # call_status/call_direction should rebroadcast conversation_updated.
  def allowed_keys?
    super || call_attributes_changed?
  end

  def with_captain_activity_context(reason:, reason_type:, decision_key: nil)
    previous_key = captain_decision_key
    self.captain_decision_key = decision_key
    previous_reason = captain_activity_reason
    previous_reason_type = captain_activity_reason_type

    self.captain_activity_reason = reason
    self.captain_activity_reason_type = reason_type
    yield
  ensure
    self.captain_decision_key = previous_key
    self.captain_activity_reason = previous_reason
    self.captain_activity_reason_type = previous_reason_type
  end

  private

  def rotate_captain_assignment_version
    return if [ai_assignee_type, ai_assignee_type_in_database].exclude?('Captain::Assistant')
    return unless will_save_change_to_status? || will_save_change_to_assignee_id? || will_save_change_to_inbox_id? ||
                  will_save_change_to_assignee_agent_bot_id? || will_save_change_to_ai_assignee_type?

    self.additional_attributes = additional_attributes.merge(::Captain::Conversation::TurnAuthority::ASSIGNMENT_KEY => SecureRandom.uuid)
  end

  def record_captain_control_transition
    return if @captain_skip_assistant

    decision = Captain::Decisions::ControlRecording.transition(self)
    self.captain_control_decision_key = decision&.decision_key
  end

  def cancel_completion_signal
    return unless will_save_change_to_status? || will_save_change_to_assignee_id? ||
                  will_save_change_to_assignee_agent_bot_id? || will_save_change_to_ai_assignee_type?

    ::Captain::Conversation::CompletionSignal.cancel(self)
  end

  def determine_conversation_status
    super
    return unless pending?
    return if inbox.external_bot_active?

    assistant = inbox.captain_assistant
    return if assistant.blank?

    result = assistant.engagement_result(contact, self)
    unless result[:engages]
      record_captain_skip(assistant, result)
      self.status = :open
      return
    end

    self.ai_assignee = assistant if assignee_id.blank?
  end

  # The note only explains the skip; it must never break creating or reopening the conversation.
  def create_captain_skip_activity
    return unless @captain_skip_assistant && open?

    assistant = @captain_skip_assistant
    @captain_skip_assistant = nil
    Captain::EngagementActivity.new(self, assistant).perform
  rescue StandardError => e
    Rails.logger.error("Captain skip activity failed for conversation #{id}: #{e.class}")
  end

  def handle_resolved_status_change
    super
    update_applied_sla_completion
  end

  def update_applied_sla_completion
    return unless saved_change_to_status?

    current_applied_sla = applied_sla
    return if current_applied_sla.blank?

    terminal_sla = current_applied_sla.sla_status.in?(%w[hit missed])
    return if terminal_sla && (!resolved? || current_applied_sla.completed_at.present?)

    current_applied_sla.update!(completed_at: resolved? ? Time.current : nil)
  end

  def call_attributes_changed?
    return false if previous_changes['additional_attributes'].blank?

    # Compare before/after values for call keys — checking key presence alone
    # rebroadcasts on any unrelated additional_attributes write once the keys exist.
    before, after = previous_changes['additional_attributes']
    %w[call_status call_direction].any? { |key| (before || {})[key] != (after || {})[key] }
  end
end
