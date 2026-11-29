class Conversations::EventDataPresenter < SimpleDelegator
  def push_data
    {
      additional_attributes: additional_attributes,
      can_reply: can_reply?,
      channel: inbox.try(:channel_type),
      contact_inbox: contact_inbox,
      id: display_id,
      inbox_id: inbox_id,
      campaign_id: campaign_id,
      messages: push_messages,
      labels: label_list,
      meta: push_meta,
      status: status,
      display_status: display_status,
      **push_bot_state,
      custom_attributes: custom_attributes,
      unread_count: unread_incoming_messages.count,
      priority: priority,
      **push_timestamps
    }
  end

  # Like #push_data but with message text normalized for external integrations (webhooks).
  def webhook_data
    push_data.merge(
      account: account.webhook_data,
      messages: webhook_push_messages
    )
  end

  # The widget learns the conversation's id, inbox, read state and status, not the contact or the agents
  def widget_data
    {
      id: display_id,
      inbox_id: inbox_id,
      contact_last_seen_at: contact_last_seen_at.to_i,
      status: status
    }
  end

  private

  def push_messages
    [messages.where(account_id: account_id).chat.last&.push_event_data].compact
  end

  def webhook_push_messages
    [messages.where(account_id: account_id).chat.last&.webhook_push_event_data].compact
  end

  def push_meta
    meta = {
      sender: contact.push_event_data,
      assignee: assigned_entity&.push_event_data,
      assignee_type: assignee_type,
      team: team&.push_event_data,
      hmac_verified: contact_inbox&.hmac_verified
    }
    campaign = campaign_meta
    meta[:campaign] = campaign if campaign.present?
    meta
  end

  def campaign_meta
    return unless campaign_id.present? && campaign.present?

    { id: campaign.display_id, title: campaign.title, color: campaign.color }
  end

  def push_bot_state
    {
      bot_handling: bot_handling?,
      captain_state: captain_state,
      captain_assistant: captain_assistant_data,
      captain_handed_off_at: captain_handed_off_at&.to_i
    }
  end

  def push_timestamps
    {
      snoozed_until: snoozed_until,
      first_reply_created_at: first_reply_created_at,
      waiting_since: waiting_since.to_i,
      agent_last_seen_at: agent_last_seen_at.to_i,
      contact_last_seen_at: contact_last_seen_at.to_i,
      last_activity_at: last_activity_at.to_i,
      last_message_at: last_message_at&.to_f,
      timestamp: last_activity_at.to_i,
      created_at: created_at.to_i,
      updated_at: updated_at.to_f
    }
  end
end
Conversations::EventDataPresenter.prepend_mod_with('Conversations::EventDataPresenter')
