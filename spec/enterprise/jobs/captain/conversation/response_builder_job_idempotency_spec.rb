require 'rails_helper'

RSpec.describe Captain::Conversation::ResponseBuilderJob, type: :job do
  self.use_transactional_tests = false
  include_context 'with an empty database after the example'

  let(:account) { create(:account) }
  let(:inbox) { create(:inbox, account: account) }
  let(:assistant) { create(:captain_assistant, account: account) }
  let(:conversation) { create(:conversation, account: account, inbox: inbox, status: :pending, ai_assignee: assistant) }
  let(:message) { create(:message, conversation: conversation, account: account, message_type: :incoming) }
  let(:payload) { described_class.new(conversation, assistant, message.id).serialize }
  let(:response) { { 'response_parts' => [{ 'text' => 'Delivered', 'citation_indexes' => [] }] } }
  let(:runner) { instance_double(Captain::Assistant::AgentRunnerService) }

  before do
    put_account_on_plan(account, monthly_messages: 10)
    account.enable_features!(:captain_integration, :captain_integration_v2)
    create(:captain_inbox, inbox: inbox, captain_assistant: assistant)
    allow(Captain::Assistant::AgentRunnerService).to receive(:new).and_return(runner)
    allow(runner).to receive_messages(generate_response: response, last_run_result: nil, response_discarded?: false, handoff_completed?: false)
  end

  it 'publishes and charges once for repeated successful serialized payloads' do
    serialized = payload

    3.times { described_class.execute(serialized) }

    expect(conversation.messages.where(content: 'Delivered', private: false).count).to eq(1)
    expect(account.current_usage_period.reload.responses_consumed).to eq(1)
    expect(conversation.captain_decisions.where(kind: 'reply').count).to eq(1)
    expect(runner).to have_received(:generate_response).once
    expect(message.reload.captain_turn_result).to include('message_id' => conversation.messages.where(content: 'Delivered').sole.id)
    [message.push_event_data, message.widget_push_event_data, message.webhook_push_event_data].each do |data|
      expect(data).not_to have_key(:captain_turn_result)
    end
  end

  it 'does not publish or charge again when typing-off fails after the commit' do
    serialized = payload
    allow(Rails.configuration.dispatcher).to receive(:dispatch).and_call_original
    allow(Rails.configuration.dispatcher).to receive(:dispatch).with(
      Events::Types::CONVERSATION_TYPING_OFF, kind_of(Time), anything
    ).and_raise(StandardError, 'typing-off failed')

    expect { described_class.execute(serialized) }.to raise_error(StandardError, 'typing-off failed')
    described_class.execute(serialized)

    expect(conversation.messages.where(content: 'Delivered', private: false).count).to eq(1)
    expect(account.current_usage_period.reload.responses_consumed).to eq(1)
    expect(AiUsageReservation.where(released_at: nil)).to be_empty
  end

  it 'claims a running turn before a concurrent duplicate can reserve or run tools' do
    serialized = payload
    generating = Queue.new
    finish = Queue.new
    calls = Queue.new
    allow(runner).to receive(:generate_response) do
      calls << true
      if calls.size == 1
        generating << true
        Timeout.timeout(20) { finish.pop }
      end
      response
    end
    first = Thread.new do
      ActiveRecord::Base.connection_pool.with_connection { described_class.execute(serialized.deep_dup) }
    end
    Timeout.timeout(20) { generating.pop }

    described_class.execute(serialized.deep_dup)
    finish << true
    first.value

    expect(calls.size).to eq(1)
    expect(conversation.messages.where(content: 'Delivered', private: false).count).to eq(1)
    expect(account.current_usage_period.reload.responses_consumed).to eq(1)
    expect(AiUsageReservation.where(released_at: nil)).to be_empty
  ensure
    finish&.push(true)
    first&.join(25)
    first&.kill if first&.alive?
  end

  it 'refunds only once and leaves no published result when the publication transaction rolls back' do
    job = described_class.new(conversation, assistant, message.id)
    metered_account = conversation.account
    allow(metered_account).to receive(:finish_captain_ai_usage!).and_call_original
    allow(job).to receive(:complete_turn!).and_wrap_original do |original, *arguments|
      original.call(*arguments)
      raise StandardError, 'rollback after saving turn result'
    end

    2.times { job.perform_now }

    expect(conversation.messages.where(content: 'Delivered', private: false)).to be_empty
    expect(message.reload.captain_turn_result).to be_nil
    expect(account.current_usage_period.reload.responses_consumed).to eq(0)
    expect(AiUsageReservation.where(released_at: nil)).to be_empty
    expect(metered_account).to have_received(:finish_captain_ai_usage!).once
  end

  it 'does not consume a newer V1 turn again after an older turn publishes late' do
    account.disable_features!(:captain_integration_v2)
    first_payload = payload
    generating = Queue.new
    finish = Queue.new
    calls = Queue.new
    chat = instance_double(Captain::Llm::AssistantChatService)
    allow(Captain::Llm::AssistantChatService).to receive(:new).and_return(chat)
    allow(chat).to receive(:generate_response) do
      calls << true
      index = calls.size
      if index == 1
        generating << true
        Timeout.timeout(20) { finish.pop }
      end
      { 'response' => "Reply #{index}" }
    end
    first = Thread.new do
      ActiveRecord::Base.connection_pool.with_connection { described_class.execute(first_payload.deep_dup) }
    end
    Timeout.timeout(20) { generating.pop }
    newer = create(:message, conversation: conversation, account: account, message_type: :incoming, content: 'Second question')
    second_payload = described_class.new(conversation, assistant, newer.id).serialize
    described_class.execute(second_payload.deep_dup)
    finish << true
    first.value

    described_class.execute(second_payload.deep_dup)

    aggregate_failures do
      expect(calls.size).to eq(2)
      expect(conversation.messages.outgoing.where(private: false, sender: assistant).count).to eq(2)
      expect(account.current_usage_period.reload.responses_consumed).to eq(2)
    end
  ensure
    finish&.push(true)
    first&.join(25)
    first&.kill if first&.alive?
  end
end
