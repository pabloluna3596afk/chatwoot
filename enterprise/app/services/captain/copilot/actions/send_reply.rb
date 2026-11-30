class Captain::Copilot::Actions::SendReply < Captain::Copilot::Actions::BaseAction
  NAME = 'send_reply'.freeze
  RESOURCE = 'conversations'.freeze
  DESCRIPTION = 'Send a reply to the customer in each conversation, as the agent. Every conversation gets the same text. ' \
                'Arguments: content, the complete text without Liquid tags. The agent reads it before approving. ' \
                'Automatic translation must be off so the approved text is sent without another provider call.'.freeze
  ARGUMENTS = {
    type: 'object', additionalProperties: false, required: %w[content],
    properties: { content: { type: 'string', minLength: 1, maxLength: 150_000 } }
  }.deep_stringify_keys.freeze

  # The agent approved a reply to conversations as they were when it was proposed, so a reply is not sent to one that has
  # since been resolved, reopened or snoozed. The time of the last status change also catches a status that changed back,
  # such as a conversation resolved and then reopened by the customer.
  def proposal_values(ids)
    return @snapshots if @snapshots

    @snapshots = begin
      scope = Captain::Copilot::Resources::Conversations.new(account: @account, user: @user).scope
      snapshots = scope.where(id: ids).includes(:contact, :contact_inbox, :inbox).index_with { |conversation| snapshot(conversation) }
                       .transform_keys { |conversation| conversation.id.to_s }
      raise ArgumentError, 'The selection is no longer accessible. Select the conversations again.' if snapshots.size != ids.size

      if snapshots.values.any? { |value| value.fetch('auto_translate_enabled') }
        raise ArgumentError, 'Turn off automatic translation for these conversations before approving their exact reply text'
      end

      snapshots
    end
  end

  # Uses the message builder that agent replies use, so delivery, events and activity work as they do for a reply typed in
  # the dashboard. The message is saved with its item, and delivery starts after that commit, so a retry never sends twice.
  def perform(conversation)
    approved = @proposal_values.fetch(conversation.id.to_s)
    if snapshot(conversation) != approved
      raise Captain::Copilot::ActionNotApplicableError,
            'The conversation status or recipient has changed since approval was requested, so the reply was not sent'
    end
    unless conversation.can_reply?
      raise Captain::Copilot::ActionNotApplicableError,
            "The channel's reply window has closed, so the reply was not sent"
    end

    Messages::MessageBuilder.new(@user, conversation, { content: @arguments['content'], private: false }).perform
    :applied
  end

  def card(ids)
    super.merge(content: @arguments['content'], warning: 'SEND_REPLY', recipients: proposal_values(ids).values.map do |value|
      value.fetch('recipient')
    end)
  end

  private

  def validate!
    return unless @arguments['content'].match?(/{{|{%/)

    raise ArgumentError, 'Send the complete reply text without Liquid variables or tags, so the agent approves the exact text'
  end

  def snapshot(conversation)
    contact = conversation.contact.reload
    inbox = conversation.inbox.reload
    contact_inbox = conversation.contact_inbox.reload
    {
      'auto_translate_enabled' => conversation.auto_translate_enabled?,
      'status' => conversation.status, 'status_changed_at' => conversation.status_changed_at&.iso8601(6),
      'contact_id' => contact.id, 'contact_inbox_id' => contact_inbox.id, 'inbox_id' => inbox.id,
      'channel_type' => inbox.channel_type, 'channel_id' => inbox.channel_id, 'source_id' => contact_inbox.source_id,
      'recipient' => {
        'label' => "##{conversation.display_id}: #{contact.name} (#{inbox.name})",
        'destination' => [contact.email, contact.phone_number].compact_blank.join(', '),
        'url' => "/app/accounts/#{@account.id}/conversations/#{conversation.display_id}"
      }
    }
  end
end
