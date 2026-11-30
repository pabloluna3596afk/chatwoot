require 'rails_helper'

RSpec.describe Captain::Tools::Copilot::ActService do
  let(:account) { create(:account) }
  let(:user) { create(:user, :administrator, account: account) }
  let(:thread) { create(:captain_copilot_thread, account: account, user: user) }
  let(:message) { create(:captain_copilot_message, copilot_thread: thread) }
  let(:turn) { CopilotRun::Turn.create!(account: account, user: user, copilot_thread: thread, copilot_message: message) }
  let(:conversation) { create(:conversation, account: account) }
  let(:label) { create(:label, account: account) }
  let(:collection) do
    CopilotRun::Collection.create!(account: account, user: user, copilot_thread: thread, status: :completed,
                                   context: { resource: 'conversations', selected_ids: [conversation.id], filters: {}, as_of: Time.current.iso8601 })
  end
  let(:tool) do
    described_class.new(thread.assistant, user: user, run: turn, lease_token: turn.claim)
                   .tap { |instance| instance.tool_call = turn.tool_calls.create!(call_id: 'act-1', name: 'act') }
  end

  before do
    account.enable_features!('captain_integration')
    put_account_on_plan(account, captain_copilot_responses: 1)
    Captain::Copilot::RunUsage.new(turn).reserve!(lease_token: tool.lease_token)
  end

  it 'freezes the selection, persists a five-minute card, and replays without another proposal or mutation' do
    2.times { tool.execute(saved_set_id: collection.id, action: 'add_labels', arguments: { labels: [label.title] }) }
    action = tool.tool_call.reload.background_run
    expect(CopilotRun::Action.count).to eq(1)
    expect(action.target_ids).to eq([conversation.id])
    expect(action.approval_card.message['approval']).to include(
      'count' => 1, 'status' => 'awaiting_approval', 'expires_at' => (action.created_at + 5.minutes).to_i
    )
    expect(conversation.reload.label_list).to be_empty
    collection.update!(context: collection.context.merge('selected_ids' => []))
    expect(action.reload.target_ids).to eq([conversation.id])
    expect(Captain::Copilot::ActionJob).not_to have_been_enqueued
  end

  it 'rejects another owner or resource, unknown labels, malformed arguments and more than 500 targets' do
    foreign = create(:captain_copilot_thread, account: account)
    collection.update!(copilot_thread: foreign, user: foreign.user)
    expect { tool.execute(saved_set_id: collection.id, action: 'add_labels', arguments: { labels: [label.title] }) }
      .to raise_error(ActiveRecord::RecordNotFound)
    collection.update!(copilot_thread: thread, user: user, context: collection.context.merge('selected_ids' => (1..501).to_a))
    expect { tool.execute(saved_set_id: collection.id, action: 'add_labels', arguments: { labels: [label.title] }) }
      .to raise_error(ArgumentError, /At most 500/)
    expect { tool.execute(saved_set_id: collection.id, action: 'add_labels', arguments: { labels: ['unknown'] }) }
      .to raise_error(ArgumentError, /Unknown labels/)
    expect { tool.execute(saved_set_id: collection.id, action: 'add_labels', arguments: { labels: label.title }) }
      .to raise_error(ArgumentError, /Invalid arguments/)
    collection.update!(context: collection.context.merge('resource' => 'contacts'))
    expect { tool.execute(saved_set_id: collection.id, action: 'add_labels', arguments: { labels: [label.title] }) }
      .to raise_error(ArgumentError, /source holds contacts/)
  end

  it 'shows the full public reply and every recipient before approval without creating a message' do
    tool.execute(saved_set_id: collection.id, action: 'send_reply', arguments: { content: "Hello, your request is ready.\nThank you." })
    action = tool.tool_call.reload.background_run
    approval = action.approval_card.message.fetch('approval')
    expect(approval).to include('content' => "Hello, your request is ready.\nThank you.", 'warning' => 'SEND_REPLY')
    expect(approval.fetch('recipients').sole).to include(
      'label' => "##{conversation.display_id}: #{conversation.contact.name} (#{conversation.inbox.name})",
      'destination' => conversation.contact.email
    )
    expect(conversation.messages.outgoing).to be_empty
    expect(action.context.fetch('proposal_values').fetch(conversation.id.to_s)).to include(
      'status' => conversation.status, 'status_changed_at' => conversation.status_changed_at.iso8601(6)
    )
  end

  it 'rejects Liquid that could alter the approved text and automatic translation that uses another provider receipt' do
    expect { tool.execute(saved_set_id: collection.id, action: 'send_reply', arguments: { content: 'Hello {{ contact.name }}' }) }
      .to raise_error(ArgumentError, /without Liquid/)
    allow_any_instance_of(Conversation).to receive(:auto_translate_enabled?).and_return(true) # rubocop:disable RSpec/AnyInstance
    expect { tool.execute(saved_set_id: collection.id, action: 'send_reply', arguments: { content: 'Hello' }) }
      .to raise_error(ArgumentError, /Turn off automatic translation/)
    expect(CopilotRun::Action.count).to eq(0)
  end
end
