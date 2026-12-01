require 'agents'

class Captain::Tools::BasePublicTool < Agents::Tool
  NEWER_MESSAGE_ARRIVED = 'Tool skipped because a newer customer message arrived'.freeze
  AUTHORITY_LOST = 'Tool skipped because Captain no longer owns this conversation turn'.freeze

  def self.model_fills_verified_values? = false

  def initialize(assistant)
    @assistant = assistant
    super()
  end

  def read_only? = false

  def for_copilot = self

  def self.register_generated(namespace, class_name, tool_class)
    namespace.send(:remove_const, class_name) if namespace.const_defined?(class_name, false)
    namespace.const_set(class_name, tool_class)
  end

  def execute(tool_context, **params)
    return execute_authorized(tool_context, **params) if tool_context.state[:source].present?

    conversation = find_conversation(tool_context.state)
    return failure_result(AUTHORITY_LOST, tool_context.state) unless conversation

    conversation.with_lock do
      next failure_result(AUTHORITY_LOST, tool_context.state) unless Captain::Conversation::TurnAuthority.authorized?(
        conversation, @assistant, tool_context.state[:captain_turn]
      )

      execute_authorized(tool_context, **params)
    end
  end

  def execute_authorized(tool_context, **params)
    Captain::Assistant::TransientErrors.mark_side_effect!(tool_context.state.dig(:conversation, :id)) unless read_only?
    return perform(tool_context, **params) unless captain_v2_enabled?
    return perform(tool_context, **params) if read_only?
    return failure_result(NEWER_MESSAGE_ARRIVED, tool_context.state) if newer_customer_message_arrived?(tool_context.state)

    perform(tool_context, **params)
  end

  def active?
    # Public tools are always active
    true
  end

  def permissions
    # Override in subclasses to specify required permissions
    # Returns empty array for public tools (no permissions required)
    []
  end

  private

  def account_scoped(model_class)
    model_class.where(account_id: @assistant.account_id)
  end

  def failure_result(message, state)
    state&.dig(:source) == 'playground' ? "ERROR: #{message}" : message
  end

  def find_conversation(state)
    conversation_id = state&.dig(:conversation, :id)
    return nil unless conversation_id

    account_scoped(::Conversation).find_by(id: conversation_id)
  end

  def find_contact(state)
    contact_id = state&.dig(:contact, :id)
    return nil unless contact_id

    account_scoped(::Contact).find_by(id: contact_id)
  end

  def captain_v2_enabled?
    @assistant.account.feature_enabled?('captain_integration_v2')
  end

  def newer_customer_message_arrived?(state)
    responding_to_message_id = state&.dig(:responding_to_message_id)
    return false if responding_to_message_id.blank?

    conversation_id = state&.dig(:conversation, :id)

    ::Message.uncached do
      account_scoped(::Message)
        .where(conversation_id: conversation_id)
        .captain_response_triggering
        .exists?(['messages.id > ?', responding_to_message_id])
    end
  end

  def log_tool_usage(action, details = {})
    Rails.logger.info do
      "#{self.class.name}: #{action} for assistant #{@assistant&.id} - #{details.inspect}"
    end
  end
end
