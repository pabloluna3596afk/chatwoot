# The messages that open every Copilot turn: the instructions with the tools, the account, and the conversation the
# agent is viewing. Included by Captain::Copilot::TurnService, which sets the run, account, assistant, user, tools and
# viewed conversation.
module Captain::Copilot::TurnPrompt
  private

  # The workflow instructions are the whole prompt. The old Copilot prompt in ChatService was written for a helper
  # without tools, and its rules to ask before acting, keep answers short and cite sources worked against them. The
  # instructions explain Chatwoot's fields, because without them the model treats status and priority as content. The
  # current time is the turn's own, so a retried or resumed turn reads the same dates, in the account reporting time zone.
  def system_message
    current_time = @run.created_at.in_time_zone(@account.reporting_timezone.presence || Time.zone)
    instructions = Captain::PromptRenderer.render('copilot_workflows', product_name: @assistant.config['product_name'],
                                                                       user_name: @user.name, user_id: @user.id,
                                                                       product_guide: @tools.any? { |tool| tool.name == 'search_product_guide' },
                                                                       current_time: current_time.iso8601)
    tools = @tools.map { |tool| "- #{tool.name}: #{tool.description}" }.join("\n")
    { role: 'system', content: "#{instructions}\n\nTools:\n#{tools}" }
  end

  def account_message
    { role: 'system', content: "Account ID #{@account.id}. Answer in the language of the agent's latest message. Only when that message " \
                               "has no clear language, answer in #{@account.locale_english_name}." }
  end

  def viewed_conversation_message
    return if @conversation.blank?

    { role: 'system', content: "You are currently viewing the conversation with the following details:\n" \
                               "Conversation ID: #{@conversation_id}\nContact ID: #{@conversation.contact_id}" }
  end
end
