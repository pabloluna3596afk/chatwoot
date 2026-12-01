require 'rails_helper'

RSpec.describe Captain::Tools::BasePublicTool, :captain_llm_key do
  let(:account) { create(:account) }
  let(:assistant) { create(:captain_assistant, account: account) }
  let(:inbox) { create(:inbox, account: account) }
  let!(:connection) { create(:captain_inbox, inbox: inbox, captain_assistant: assistant) }
  let(:conversation) { create(:conversation, account: account, inbox: inbox, status: :pending, ai_assignee: assistant) }
  let(:message) { create(:message, account: account, conversation: conversation, message_type: :incoming) }
  let(:context) do
    Struct.new(:state).new({ conversation: { id: conversation.id }, responding_to_message_id: message.id,
                             captain_turn: Captain::Conversation::TurnAuthority.capture(conversation, assistant, message.id) })
  end

  before { account.enable_features!(:captain_integration, :captain_integration_v2) }

  parameter_values = {
    note: 'Internal note', label_name: 'priority', priority: 'high', email: 'customer@example.test', code: '123456',
    start: '2026-12-03T15:00:00Z', new_start: '2026-12-03T16:00:00Z', event_id: '17', query: 'hours',
    flow_id: 1, template_name: 'welcome', language: 'en', reason: 'Customer request'
  }
  changes = %i[human pending_human replacement disconnected reassigned resolved external_bot feature_disabled]
  %w[AddContactNoteTool AddPrivateNoteTool AddLabelToConversationTool UpdatePriorityTool
     SendEmailVerificationCodeTool VerifyEmailCodeTool HttpTool McpTool PublicHttpTool PublicMcpTool
     BookAppointmentTool CancelAppointmentTool RescheduleAppointmentTool ConfirmAppointmentTool
     ProposeAppointmentTool CheckAvailabilityTool AppointmentListTool FaqLookupTool FlowCatalogTool
     TemplateCatalogTool SendFlowTool SendTemplateTool ResolveConversationTool HandoffTool].each do |name|
    changes.each do |change|
      it "blocks #{name} before dispatch after #{change}" do
        tool_class = "Captain::Tools::#{name}".constantize
        arguments = case name
                    when 'HttpTool', 'PublicHttpTool' then [build(:captain_custom_tool, account: account, http_method: 'POST')]
                    when 'McpTool', 'PublicMcpTool' then [nil, nil]
                    else []
                    end
        tool = tool_class.new(assistant, *arguments)
        required = tool.method(:perform).parameters.filter_map { |kind, key| key if kind == :keyreq }
        parameters = required.index_with { |key| parameter_values.fetch(key) }
        allow(tool).to receive_messages(read_only?: false, perform: 'effect')
        captured = context
        expect(tool.execute(captured, **parameters)).to eq('effect')
        Captain::Assistant::TransientErrors.reset!(conversation.id)
        case change
        when :human
          conversation.update!(status: :open, assignee: create(:user, account: account))
        when :pending_human
          conversation.update!(assignee: create(:user, account: account))
        when :replacement
          conversation.update!(ai_assignee: create(:captain_assistant, account: account))
        when :disconnected
          connection.destroy!
        when :reassigned
          conversation.update!(status: :open)
          conversation.update!(status: :pending, ai_assignee: assistant)
        when :resolved
          conversation.resolved!
        when :external_bot
          create(:agent_bot_inbox, inbox: inbox)
        when :feature_disabled
          Account.find(account.id).disable_features!(:captain_integration)
        end

        tool.execute(captured, **parameters)

        expect(tool).to have_received(:perform).once
        expect(Captain::Assistant::TransientErrors).not_to be_side_effect_ran(conversation.id)
      ensure
        Captain::Assistant::TransientErrors.reset!(conversation.id)
      end
    end
  end
end
