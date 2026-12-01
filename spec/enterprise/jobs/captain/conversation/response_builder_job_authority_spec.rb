require 'rails_helper'

RSpec.describe Captain::Conversation::ResponseBuilderJob, type: :job do
  let(:account) { create(:account) }
  let(:assistant) { create(:captain_assistant, account: account) }
  let(:inbox) { create(:inbox, account: account) }
  let!(:connection) { create(:captain_inbox, inbox: inbox, captain_assistant: assistant) }
  let(:conversation) { create(:conversation, account: account, inbox: inbox, status: :pending, ai_assignee: assistant) }
  let(:message) { create(:message, account: account, conversation: conversation, message_type: :incoming) }
  let(:runner) { instance_double(Captain::Assistant::AgentRunnerService) }
  let(:payload) { described_class.new(conversation, assistant, message.id).serialize }

  before do
    put_account_on_plan(account)
    account.enable_features!(:captain_integration, :captain_integration_v2)
    allow(Captain::Assistant::AgentRunnerService).to receive(:new).and_return(runner)
    allow(runner).to receive_messages(generate_response: { 'response_parts' => [{ 'text' => 'Delivered', 'citation_indexes' => [] }] },
                                      last_run_result: nil, response_discarded?: false, handoff_completed?: false)
  end

  %i[replacement disconnection external_bot reassignment reconnection feature_disabled].each do |change|
    it "does not reserve or generate for a serialized turn after #{change}" do
      serialized = payload
      case change
      when :replacement
        other = create(:captain_assistant, account: account)
        connection.update!(captain_assistant: other)
        conversation.update!(ai_assignee: other)
      when :disconnection
        connection.destroy!
      when :external_bot
        create(:agent_bot_inbox, inbox: inbox)
      when :reassignment
        conversation.update!(status: :open, assignee: create(:user, account: account))
        conversation.update!(status: :pending, assignee: nil, ai_assignee: assistant)
      when :reconnection
        connection.destroy!
        create(:captain_inbox, inbox: inbox, captain_assistant: assistant)
      when :feature_disabled
        account.disable_features!(:captain_integration)
      end

      described_class.execute(serialized)

      expect(runner).not_to have_received(:generate_response)
      expect(account.current_usage_period.reload.responses_consumed).to eq(0)
      expect(account.current_usage_period.ai_usage_reservations).to be_empty
      expect(account.messages.outgoing.where(private: false)).to be_empty
    end
  end

  it 'discards legacy payloads without charging' do
    serialized = payload.except('captain_turn')

    described_class.execute(serialized)

    expect(runner).not_to have_received(:generate_response)
    expect(account.current_usage_period.reload.responses_consumed).to eq(0)
    expect(account.current_usage_period.ai_usage_reservations).to be_empty
  end

  it 'revalidates ownership after generation before publishing' do
    allow(runner).to receive(:generate_response) do
      connection.destroy!
      { 'response_parts' => [{ 'text' => 'Delivered', 'citation_indexes' => [] }] }
    end

    described_class.execute(payload)

    expect(account.current_usage_period.reload.responses_consumed).to eq(0)
    expect(account.messages.outgoing.where(private: false)).to be_empty
  end

  it 'does not send a quota handoff when a person takes over while the pool is exhausted' do
    human = create(:user, account: account)
    incoming = message
    allow(conversation.account).to receive(:reserve_captain_ai_usage!) do
      Conversation.find(conversation.id).update!(status: :open, assignee: human)
      false
    end

    described_class.perform_now(conversation, assistant, incoming.id)

    expect(conversation.reload.assignee).to eq(human)
    expect(conversation.messages.outgoing).to be_empty
    expect(account.current_usage_period.reload.responses_consumed).to eq(0)
  end

  %i[reassignment invalid_connection].each do |change|
    it "keeps the scheduled authority after #{change} before queue serialization" do
      assistant.update!(reply_delay_seconds: 0)
      allow(MessageTemplates::HookExecutionService).to receive(:new).and_return(
        instance_double(MessageTemplates::HookExecutionService, perform: nil)
      )
      scheduler = Captain::Conversation::ResponseSchedulerService.new(message: message)
      connection.destroy! if change == :invalid_connection
      serialized = nil
      allow(described_class).to receive(:perform_later) do |*arguments|
        if change == :reassignment
          conversation.update!(status: :open)
          conversation.update!(status: :pending, ai_assignee: assistant)
        else
          create(:captain_inbox, inbox: inbox, captain_assistant: assistant)
        end
        serialized = described_class.new(*arguments).serialize
      end

      scheduler.perform
      expect(serialized).to be_present
      described_class.execute(serialized)

      expect(runner).not_to have_received(:generate_response)
      expect(account.current_usage_period.reload.responses_consumed).to eq(0)
      expect(account.current_usage_period.ai_usage_reservations).to be_empty
    end
  end
end
