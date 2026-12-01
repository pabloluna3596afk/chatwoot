require 'rails_helper'

RSpec.describe Captain::Tools::BasePublicTool do
  self.use_transactional_tests = false
  include_context 'with an empty database after the example'

  let(:account) { create(:account) }
  let(:assistant) { create(:captain_assistant, account: account) }
  let(:inbox) { create(:inbox, account: account) }
  let(:conversation) { create(:conversation, account: account, inbox: inbox, status: :pending, ai_assignee: assistant) }
  let(:message) { create(:message, conversation: conversation, account: account, message_type: :incoming) }
  let(:context) do
    Struct.new(:state).new({ conversation: { id: conversation.id }, responding_to_message_id: message.id,
                             captain_turn: Captain::Conversation::TurnAuthority.capture(conversation, assistant, message.id) })
  end

  before do
    account.enable_features!(:captain_integration, :captain_integration_v2)
    create(:captain_inbox, inbox: inbox, captain_assistant: assistant)
  end

  it 'waits for a human takeover transaction and never creates the stale private note' do
    captured = context
    human = create(:user, account: account)
    locked = Queue.new
    release = Queue.new
    inspected = Queue.new
    takeover = Thread.new do
      ActiveRecord::Base.connection_pool.with_connection do
        row = Conversation.find(conversation.id)
        row.with_lock do
          locked << true
          Timeout.timeout(20) { release.pop }
          row.update!(status: :open, assignee: human)
        end
      end
    end
    Timeout.timeout(20) { locked.pop }
    tool = Captain::Tools::AddPrivateNoteTool.new(assistant)
    allow(tool).to receive(:find_conversation).and_wrap_original do |original, state|
      row = original.call(state)
      inspected << true
      row
    end
    execution = Thread.new do
      ActiveRecord::Base.connection_pool.with_connection { tool.execute(captured, note: 'Stale tool note') }
    end
    Timeout.timeout(20) { inspected.pop }
    release << true

    result = execution.value
    takeover.value

    expect(conversation.messages.where(content: 'Stale tool note')).to be_empty
    expect(result).to eq(described_class::AUTHORITY_LOST)
    expect(conversation.reload.assignee).to eq(human)
  ensure
    release&.push(true)
    takeover&.join(25)
    takeover&.kill if takeover&.alive?
    execution&.join(25)
    execution&.kill if execution&.alive?
  end

  %i[v1 v2].each do |version|
    it "emits #{version} handoff only after the common tool transaction commits" do
      account.disable_features!(:captain_integration_v2) if version == :v1
      captured = context
      observed = []
      allow(Captain::ConversationEvents).to receive(:handed_off) do |**_arguments|
        observed << Thread.new do
          ActiveRecord::Base.connection_pool.with_connection { Conversation.find(conversation.id).status }
        end.value
      end

      Captain::Tools::HandoffTool.new(assistant).execute(captured, reason_category: 'customer_request')

      expect(observed).to eq(['open'])
      expect(conversation.messages.where(private: true).count).to eq(1)
    end
  end
end
