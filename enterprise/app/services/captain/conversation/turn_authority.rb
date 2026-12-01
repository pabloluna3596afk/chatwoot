# A queued job keeps this snapshot across retries. Reassignment or reconnection
# invalidates it even when the same assistant eventually owns the conversation again.
class Captain::Conversation::TurnAuthority
  ASSIGNMENT_KEY = 'captain_assignment_version'.freeze
  SCHEDULED_KEY = 'captain_scheduled_response_turn'.freeze

  def self.queued_snapshot(conversation, assistant, message_id)
    return capture(conversation, assistant, message_id) unless conversation.additional_attributes.key?(SCHEDULED_KEY)

    message_id ||= conversation.messages.captain_response_triggering.maximum(:id)
    snapshot = conversation.additional_attributes[SCHEDULED_KEY]
    return unless snapshot

    snapshot if snapshot['assistant_id'] == assistant.id && snapshot['message_id'] == message_id
  end

  def self.capture(conversation, assistant, message_id)
    connection = CaptainInbox.find_by(inbox_id: conversation.inbox_id, captain_assistant_id: assistant.id)
    return unless connection

    message_id ||= conversation.messages.captain_response_triggering.maximum(:id)
    return unless message_id

    {
      'assignment' => conversation.additional_attributes.fetch(ASSIGNMENT_KEY, 'initial'),
      'connection' => [connection.id, connection.updated_at.utc.iso8601(6)],
      'message_id' => message_id,
      'assistant_id' => assistant.id
    }
  end

  def self.authorized?(conversation, assistant, snapshot)
    return false unless snapshot && owned?(conversation, assistant)

    ::Conversation.uncached do
      available?(conversation, assistant) && snapshot == capture(conversation, assistant, snapshot.fetch('message_id')) &&
        unconsumed?(conversation, snapshot)
    end
  end

  def self.owned?(conversation, assistant)
    conversation.pending? && conversation.assignee_id.nil? &&
      conversation.ai_assignee_type == 'Captain::Assistant' && conversation.assignee_agent_bot_id == assistant.id
  end

  def self.available?(conversation, assistant)
    !assistant.internal? && Account.find(conversation.account_id).feature_enabled?('captain_integration') &&
      !Inbox.find(conversation.inbox_id).external_bot_active?
  end

  def self.unconsumed?(conversation, snapshot)
    result = conversation.messages.where(id: snapshot.fetch('message_id')).pick(:id, :captain_turn_result)
    result && result.last&.dig('turn') != snapshot
  end
end
