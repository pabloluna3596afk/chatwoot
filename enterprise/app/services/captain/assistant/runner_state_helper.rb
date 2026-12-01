module Captain::Assistant::RunnerStateHelper
  CONVERSATION_STATE_ATTRIBUTES = %i[
    id display_id inbox_id contact_id status priority
    label_list custom_attributes additional_attributes
  ].freeze

  CONTACT_STATE_ATTRIBUTES = %i[
    id name email phone_number identifier contact_type
    custom_attributes additional_attributes
  ].freeze

  CONTACT_INBOX_STATE_ATTRIBUTES = %i[id hmac_verified].freeze

  CAMPAIGN_STATE_ATTRIBUTES = %i[id title message campaign_type description].freeze

  private

  def build_state
    state = {
      account_id: @assistant.account_id,
      assistant_id: @assistant.id,
      assistant_config: @assistant.config,
      timezone: prompt_timezone
    }
    state[:source] = @source if @source.present?
    state[:responding_to_message_id] = @responding_to_message_id if @responding_to_message_id.present?
    state[:captain_turn] = @captain_turn if @captain_turn

    build_conversation_state(state) if @conversation
    add_email_verification_state(state)
    state
  end

  # Use the business clock, shared with appointments when inbox working hours are disabled.
  def prompt_timezone
    inbox = @conversation&.inbox
    return inbox.timezone if inbox&.working_hours_enabled? && inbox.timezone.present?

    Integrations::GoogleCalendar::Timezone.for(@assistant.account).tzinfo.name
  end

  def add_email_verification_state(state)
    state[:can_verify_email] = can_verify_email?
    state[:verified_email] = email_verification.verified_email if @conversation && @source.blank?
  end

  def can_verify_email?
    return false unless @conversation.present? && @source.blank?

    @assistant.custom_tools.enabled.any?(&:requires_verified_customer?) || @assistant.mcp_agent_tools.requires_verified_customer?
  end

  def email_verification
    @email_verification ||= Captain::EmailVerification.new(@conversation)
  end

  def build_conversation_state(state)
    state[:conversation] = slice_attrs(@conversation, CONVERSATION_STATE_ATTRIBUTES)
    state[:conversation][:label_list] = @conversation.label_list.to_a
    state[:channel_type] = @conversation.inbox&.channel_type
    state[:message_length_limit] = Captain::MessageLengthLimit.for(@conversation)
    state[:contact] = slice_attrs(@conversation.contact, CONTACT_STATE_ATTRIBUTES) if @conversation.contact
    if reply_suggestion?
      state[:conversation].delete(:custom_attributes)
      state[:contact]&.delete(:custom_attributes)
    end
    state[:campaign] = slice_attrs(@conversation.campaign, CAMPAIGN_STATE_ATTRIBUTES) if @conversation.campaign
    state[:contact_inbox] = slice_attrs(@conversation.contact_inbox, CONTACT_INBOX_STATE_ATTRIBUTES) if @conversation.contact_inbox
  end

  def slice_attrs(record, keys)
    record.attributes.symbolize_keys.slice(*keys)
  end
end
