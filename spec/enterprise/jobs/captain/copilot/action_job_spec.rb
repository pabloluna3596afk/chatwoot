require 'rails_helper'

RSpec.describe Captain::Copilot::ActionJob do
  let(:account) { create(:account) }
  let(:user) { create(:user, :administrator, account: account) }
  let(:thread) { create(:captain_copilot_thread, account: account, user: user) }
  let(:message) { create(:captain_copilot_message, copilot_thread: thread) }
  let(:turn) { CopilotRun::Turn.create!(account: account, user: user, copilot_thread: thread, copilot_message: message) }
  let(:conversation) { create(:conversation, account: account) }
  let(:label) { create(:label, account: account) }
  let(:call) { turn.tool_calls.create!(call_id: 'act-1', name: 'act') }
  let(:card) { thread.copilot_messages.create!(message_type: :assistant_approval, message: { approval: { status: 'approved' } }) }
  let(:action) do
    CopilotRun::Action.create!(account: account, user: user, copilot_thread: thread, copilot_tool_call: call, status: :queued,
                               context: { action: 'add_labels', arguments: { labels: [label.title] }, target_ids: [conversation.id],
                                          approval_message_id: card.id })
  end

  before do
    account.enable_features!('captain_integration')
    put_account_on_plan(account, captain_copilot_responses: 1)
    Captain::Copilot::RunUsage.new(turn).reserve!(lease_token: turn.claim)
    turn.release!(:awaiting_background_run)
  end

  it 'commits the label and mutation receipt together, resumes once, and does not repeat the effect' do
    2.times { described_class.perform_now(action.id) }
    expect(conversation.reload.label_list).to contain_exactly(label.title)
    expect(action.reload).to be_completed
    expect(action.action_items.sole).to have_attributes(status: 'applied', attempts: 1)
    expect(turn.reload.context).to include('mutation_applied' => true, 'usage_state' => 'reserved')
    expect(Captain::Copilot::TurnJob).to have_been_enqueued.exactly(:once)
    turn.stop
    expect(turn.reload.context['usage_state']).to eq('finalized')
    expect(account.current_usage_period.copilot_responses_consumed).to eq(1)
  end

  it 'attributes label activity to the approving human and Copilot' do
    described_class.perform_now(action.id)
    expect(Current.executed_by).to be_nil
    activity = enqueued_jobs.find do |job|
      job[:job] == Conversations::ActivityMessageJob && job[:args].to_s.include?('copilot')
    end
    expect(activity).to be_present
    expect(activity[:args].to_s).to include(user.name)
  end

  it 'rolls back the mutation if recording the item fails, then retries it once' do
    allow_any_instance_of(CopilotActionItem).to receive(:update!).and_raise('write failed') # rubocop:disable RSpec/AnyInstance
    described_class.perform_now(action.id)
    expect(conversation.reload.label_list).to be_empty
    expect(turn.reload.context['mutation_applied']).to be_nil
    allow_any_instance_of(CopilotActionItem).to receive(:update!).and_call_original # rubocop:disable RSpec/AnyInstance
    described_class.perform_now(action.id)
    expect(conversation.reload.label_list).to contain_exactly(label.title)
    expect(action.action_items.sole).to be_applied
  end

  it 'skips already applied labels and rejects revoked membership and foreign account targets per row' do
    conversation.add_labels([label.title])
    other = create(:conversation)
    action.update!(context: action.context.merge('target_ids' => [conversation.id, other.id]))
    described_class.perform_now(action.id)
    expect(action.action_items.find_by!(record_id: conversation.id)).to be_skipped
    expect(action.action_items.find_by!(record_id: other.id)).to be_failed
    expect(turn.reload.context['mutation_applied']).to be_nil
    expect(other.reload.label_list).to be_empty
  end

  it 'rechecks membership after approval' do
    action
    account.account_users.find_by!(user: user).destroy!
    described_class.perform_now(action.id)
    expect(action.action_items.sole).to be_failed
    expect(conversation.reload.label_list).to be_empty
  end

  it 'keeps the applied item when an after-commit activity callback fails and never reapplies on retry' do
    allow(Conversations::ActivityMessageJob).to receive(:perform_later).and_raise('queue unavailable')
    described_class.perform_now(action.id)
    expect(conversation.reload.label_list).to contain_exactly(label.title)
    expect(action.action_items.sole).to be_applied
    expect(turn.reload.context['mutation_applied']).to be(true)
    allow(Conversations::ActivityMessageJob).to receive(:perform_later).and_call_original
    described_class.perform_now(action.id)
    expect(action.action_items.sole.attempts).to eq(1)
    expect(action.reload).to be_completed
  end

  it 'stops between rows with a truthful partial result' do
    second = create(:conversation, account: account)
    action.update!(context: action.context.merge('target_ids' => [conversation.id, second.id]))
    allow_any_instance_of(described_class).to receive(:apply).and_wrap_original do |original, *arguments| # rubocop:disable RSpec/AnyInstance
      result = original.call(*arguments)
      # Simulate Stop acquiring the turn lock between successive row transactions.
      turn.stop
      result
    end
    described_class.perform_now(action.id)
    expect(action.reload.summary).to include(applied: 1, not_processed: 1)
    expect(second.reload.label_list).to be_empty
  end

  context 'with contact actions' do
    before do
      action.update!(context: action.context.merge('action' => 'block_contacts', 'arguments' => {}, 'target_ids' => [conversation.contact_id]))
    end

    it 'blocks through the contact scope and never touches a foreign account contact' do
      other = create(:contact)
      action.update!(context: action.context.merge('target_ids' => [conversation.contact_id, other.id]))
      described_class.perform_now(action.id)
      expect(conversation.contact.reload).to be_blocked
      expect(other.reload).not_to be_blocked
      expect(action.action_items.find_by!(record_id: other.id)).to be_failed
    end

    it 'revalidates contact permissions after approval' do
      role = create(:custom_role, account: account, permissions: ['conversation_manage'])
      account.account_users.find_by!(user: user).update!(role: :agent, custom_role: role)
      described_class.perform_now(action.id)
      expect(conversation.contact.reload).not_to be_blocked
      expect(action.action_items.sole).to be_failed
    end

    it 'revalidates permission changes between two rows' do
      second = create(:contact, account: account)
      role = create(:custom_role, account: account, permissions: ['contact_manage'])
      account.account_users.find_by!(user: user).update!(role: :agent, custom_role: role)
      action.update!(context: action.context.merge('target_ids' => [conversation.contact_id, second.id]))
      allow_any_instance_of(described_class).to receive(:apply).and_wrap_original do |original, *arguments| # rubocop:disable RSpec/AnyInstance
        original.call(*arguments).tap { role.update!(permissions: ['conversation_manage']) }
      end
      described_class.perform_now(action.id)
      expect(conversation.contact.reload).to be_blocked
      expect(second.reload).not_to be_blocked
      expect(action.reload.summary).to include(applied: 1, failed: 1)
    end
  end

  context 'with approved public replies' do
    before do
      action.update!(context: action.context.merge('action' => 'send_reply', 'arguments' => { 'content' => 'Your request is ready.' }))
      action.update!(context: action.context.merge('proposal_values' => action.action.proposal_values(action.target_ids)))
    end

    it 'saves the exact reply with its item once, authored by the approving agent' do
      2.times { described_class.perform_now(action.id) }
      expect(conversation.messages.outgoing.sole).to have_attributes(content: 'Your request is ready.', private: false, sender: user)
      expect(action.action_items.sole).to have_attributes(status: 'applied', attempts: 1)
      expect(turn.reload.context['mutation_applied']).to be(true)
    end

    it 'never creates a reply before the explicit approval decision' do
      action.update!(status: :awaiting_approval)
      described_class.perform_now(action.id)
      expect(conversation.messages.outgoing).to be_empty
      expect(action.approve).to be(true)
      described_class.perform_now(action.id)
      expect(conversation.messages.outgoing.count).to eq(1)
    end

    it 'never duplicates a saved reply when its after-commit delivery callback fails' do
      allow(SendReplyJob).to receive(:perform_later).and_raise('queue unavailable')
      described_class.perform_now(action.id)
      expect(action.action_items.sole).to be_applied
      expect(conversation.messages.outgoing.count).to eq(1)
      allow(SendReplyJob).to receive(:perform_later).and_call_original
      described_class.perform_now(action.id)
      expect(conversation.messages.outgoing.count).to eq(1)
      expect(action.reload).to be_completed
    end

    it 'detects a status that changed away and back after the card was created' do
      travel 1.second do
        conversation.resolved!
        conversation.open!
      end
      described_class.perform_now(action.id)
      expect(conversation.messages.outgoing).to be_empty
      expect(action.action_items.sole).to have_attributes(status: 'failed', error: /status or recipient has changed/)
    end

    it 'refuses a changed recipient after approval' do
      conversation.contact.update!(email: 'different@example.com')
      described_class.perform_now(action.id)
      expect(conversation.messages.outgoing).to be_empty
      expect(action.action_items.sole).to be_failed
    end

    it 'reports a real partial result when stopped after the first reply' do
      second = create(:conversation, account: account)
      action.update!(context: action.context.merge('target_ids' => [conversation.id, second.id]))
      action.update!(context: action.context.merge('proposal_values' => action.action.proposal_values(action.target_ids)))
      allow_any_instance_of(described_class).to receive(:apply).and_wrap_original do |original, *arguments| # rubocop:disable RSpec/AnyInstance
        original.call(*arguments).tap { turn.stop }
      end
      described_class.perform_now(action.id)
      expect(conversation.messages.outgoing.count).to eq(1)
      expect(second.messages.outgoing).to be_empty
      expect(action.reload.summary).to include(applied: 1, not_processed: 1)
      expect(turn.reload.context['usage_state']).to eq('finalized')
    end

    context 'with a WhatsApp inbox' do
      let(:channel) { create(:channel_whatsapp, account: account, sync_templates: false, validate_provider_config: false) }
      let(:conversation) { create(:conversation, account: account, inbox: channel.inbox) }

      it 'preserves the real channel window and never creates an out-of-window reply' do
        create(:message, account: account, conversation: conversation, inbox: channel.inbox, created_at: 25.hours.ago)
        described_class.perform_now(action.id)
        expect(conversation.messages.outgoing).to be_empty
        expect(action.action_items.sole).to have_attributes(status: 'failed', error: /reply window has closed/)
      end

      it 'uses normal channel delivery with a fake provider after approval' do
        create(:message, account: account, conversation: conversation, inbox: channel.inbox)
        described_class.perform_now(action.id)
        reply = conversation.messages.outgoing.sole
        expect(reply.additional_attributes).not_to have_key('template_params')
        allow_any_instance_of(Channel::Whatsapp).to receive(:send_message).with(conversation.contact_inbox.source_id, reply) # rubocop:disable RSpec/AnyInstance
                                                                          .and_return('fake-provider-reply')
        SendReplyJob.perform_now(reply.id)
        expect(reply.reload.source_id).to eq('fake-provider-reply')
      end
    end
  end
end
