module Captain::Copilot::ReplySuggestionUsage
  private

  def stopped?
    # Suggestions always start a new thread. A new turn may already follow the
    # stopped request by the time its in-flight provider call returns.
    @copilot_thread.copilot_messages.user.order(:id).first&.message&.[]('status') == 'stopped'
  end

  def stopped_response
    @discarded = true
    { 'response' => '', 'discarded' => true, 'stopped' => true }
  end

  def reserve_copilot_usage
    @usage_reservation_id = SecureRandom.uuid
    unless @account.reserve_captain_ai_usage!(bucket: :copilot, reservation_id: @usage_reservation_id)
      @usage_reservation_id = nil
      return false
    end

    true
  end

  def close_copilot_usage
    return unless @usage_reservation_id

    method = @credit_used ? :finish_captain_ai_usage! : :release_captain_ai_usage!
    @account.public_send(method, bucket: :copilot, reservation_id: @usage_reservation_id)
  end

  def generate_metered_response(conversation, target_message)
    return persist_discarded_response unless target_message&.incoming?

    entitlement = Llm::Entitlement.new(account: @account, feature: 'copilot').call
    return { error: entitlement[:error], error_code: entitlement[:error_code] } unless entitlement[:allowed]
    return copilot_limit_response unless reserve_copilot_usage

    return stopped_response if stopped?

    response, runner = generate_metered_reply(conversation, target_message)
    raise Captain::Copilot::ReplySuggestionService::GenerationError, response['reasoning'] if response['error']

    persist_response(response, runner, conversation, target_message)
  end

  def copilot_limit_response
    entitlement = Llm::Entitlement.new(account: @account, feature: 'copilot').call
    { error: entitlement[:error], error_code: entitlement[:error_code] }
  end

  def generate_metered_reply(conversation, target_message)
    Llm::UsageContext.with(
      account: @account,
      bucket: :copilot,
      feature: 'copilot_reply_suggestion',
      context: { conversation_id: conversation.id, message_id: target_message.id, reservation_required: true, required_gate: 'captain_integration' },
      reservation_id: @usage_reservation_id
    ) { generate_reply(conversation) }
  end
end
