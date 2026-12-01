module Captain::Conversation::TurnContext
  def serialize
    prepare_turn(*arguments, queued: true) unless defined?(@captain_turn)
    super.merge('captain_turn' => @captain_turn)
  end

  def deserialize(job_data)
    # Pre-deployment jobs have no snapshot: never adopt today's authority for them.
    @captain_turn = job_data['captain_turn']
    super
  end

  private

  def prepare_response_context(conversation, assistant, message_id)
    @conversation = conversation
    @inbox = conversation.inbox
    @assistant = assistant
    @responding_to_message_id = message_id
    prepare_turn(conversation, assistant, message_id) unless defined?(@captain_turn)
  end

  def prepare_turn(conversation, assistant, message_id = nil, queued: false)
    @captain_turn = Conversation.uncached do
      observed = Conversation.find(conversation.id)
      if queued
        Captain::Conversation::TurnAuthority.queued_snapshot(observed, assistant, message_id)
      else
        Captain::Conversation::TurnAuthority.capture(observed, assistant, message_id)
      end
    end
  end

  def turn_authorized?(conversation)
    Captain::Conversation::TurnAuthority.authorized?(conversation, @assistant, @captain_turn)
  end
end
