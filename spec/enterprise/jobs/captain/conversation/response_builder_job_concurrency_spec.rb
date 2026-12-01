require 'rails_helper'

RSpec.describe Captain::Conversation::ResponseBuilderJob, type: :job do
  self.use_transactional_tests = false

  include_context 'with an empty database after the example'

  let!(:account) { create(:account) }
  let!(:inbox) { create(:inbox, account: account) }
  let!(:assistant) { create(:captain_assistant, account: account) }
  let(:runner) { instance_double(Captain::Assistant::AgentRunnerService) }

  before do
    put_account_on_plan(account, monthly_messages: 1)
    account.enable_features!(:captain_integration, :captain_integration_v2)
    create(:captain_inbox, captain_assistant: assistant, inbox: inbox)
    allow(Captain::Assistant::AgentRunnerService).to receive(:new).and_return(runner)
    allow(runner).to receive_messages(
      generate_response: { 'response_parts' => [{ 'text' => 'Delivered', 'citation_indexes' => [] }] },
      last_run_result: nil, response_discarded?: false, handoff_completed?: false
    )
  end

  it 'refunds the reservation if delivery rolls back after finishing the receipt' do
    conversation = create(:conversation, account: account, inbox: inbox, status: :pending, ai_assignee: assistant)
    message = create(:message, account: account, conversation: conversation, message_type: :incoming)
    allow(conversation.account).to receive(:finish_captain_ai_usage!).and_wrap_original do |original, **arguments|
      original.call(**arguments)
      raise StandardError, 'delivery transaction failed'
    end

    described_class.perform_now(conversation, assistant, message.id)

    expect(account.current_usage_period.reload.responses_consumed).to eq(0)
    expect(AiUsageReservation.where(released_at: nil)).to be_empty
    expect(conversation.messages.where(private: false, content: 'Delivered')).to be_empty
    expect(conversation.reload).to be_open
  end

  it 'delivers one reply and hands off the other when two jobs compete for the last unit' do
    conversations = Array.new(2) { create(:conversation, account: account, inbox: inbox, status: :pending, ai_assignee: assistant) }
    messages = conversations.map { |conversation| create(:message, account: account, conversation: conversation, message_type: :incoming) }
    conversations.each(&:reload)
    ready = Queue.new
    start = Queue.new
    conversations.each do |conversation|
      allow(conversation.account).to receive(:reserve_captain_ai_usage!).and_wrap_original do |original, **arguments|
        ready << true
        start.pop
        original.call(**arguments)
      end
    end
    attempts = conversations.zip(messages).map do |conversation, message|
      Thread.new do
        ActiveRecord::Base.connection_pool.with_connection do
          described_class.perform_now(conversation, assistant, message.id)
        end
      end
    end
    2.times { ready.pop }
    2.times { start << true }
    attempts.each(&:value)

    expect(account.current_usage_period.reload.responses_consumed).to eq(1)
    expect(conversations.map { |conversation| conversation.reload.status }).to contain_exactly('pending', 'open')
    expect(account.messages.where(private: false, content: 'Delivered').count).to eq(1)
    expect(account.messages.where(private: false, content: I18n.t('conversations.captain.handoff', locale: account.locale)).count).to eq(1)
    expect(account.messages.where(private: true).count).to eq(1)
    expect(AiUsageReservation.where(released_at: nil)).to be_empty
  ensure
    attempts&.each { |attempt| attempt.kill if attempt.alive? }
  end
end
