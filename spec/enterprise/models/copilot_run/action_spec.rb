require 'rails_helper'

RSpec.describe CopilotRun::Action do
  let(:account) { create(:account) }
  let(:user) { create(:user, :administrator, account: account) }
  let(:thread) { create(:captain_copilot_thread, account: account, user: user) }
  let(:message) { create(:captain_copilot_message, copilot_thread: thread) }
  let(:turn) { CopilotRun::Turn.create!(account: account, user: user, copilot_thread: thread, copilot_message: message) }
  let(:call) { turn.tool_calls.create!(call_id: 'act-1', name: 'act') }
  let(:card) { thread.copilot_messages.create!(message_type: :assistant_approval, message: { approval: { status: 'awaiting_approval' } }) }
  let(:action) do
    described_class.create!(account: account, user: user, copilot_thread: thread, copilot_tool_call: call, status: :awaiting_approval,
                            context: { action: 'add_labels', arguments: { labels: ['billing'] }, target_ids: [1], approval_message_id: card.id })
  end

  before do
    account.enable_features!('captain_integration')
    put_account_on_plan(account, captain_copilot_responses: 1)
    Captain::Copilot::RunUsage.new(turn).reserve!(lease_token: turn.claim)
    turn.release!(:awaiting_background_run)
  end

  it 'approves only once without completing its waiting tool' do
    expect(action.approve).to be(true)
    expect(action.approve).to be(false)
    expect(action.reject('no')).to be(false)
    expect(action.approval_card.message['approval']['status']).to eq('approved')
    expect(call.reload).not_to be_completed
    expect(Captain::Copilot::ActionJob).to have_been_enqueued.exactly(:once)
  end

  it 'expires durably at the approval boundary even if the expiry job was lost' do
    action.update!(created_at: 5.minutes.ago)
    expect(action.approve).to be(false)
    expect(action.reload).to be_expired
    expect(action.approval_card.message['approval']['status']).to eq('expired')
    expect(call.reload).to be_completed
    expect(turn.reload).to be_queued
    expect(Captain::Copilot::ActionJob).not_to have_been_enqueued
  end

  it 'does not expire early or execute after reject, supersede or stop' do
    Captain::Copilot::ApprovalExpiryJob.perform_now(action.id)
    expect(action.reload).to be_awaiting_approval
    expect(thread).not_to be_working
    expect(action.supersede).to be(true)
    expect(action.reload).to be_rejected
    expect(action.context['decision_reason']).to eq(I18n.t('captain.copilot.approval_superseded'))
    expect(action.approve).to be(false)
    expect(turn.reload.context['usage_state']).to eq('released')
  end

  it 'rejects a pending card when Stop closes the parent and releases the reservation once' do
    action
    2.times { thread.stop }
    expect(action.reload).to be_rejected
    expect(action.approve).to be(false)
    expect(turn.reload.context['usage_state']).to eq('released')
    expect(account.current_usage_period.copilot_responses_consumed).to eq(0)
  end

  it 'recovers expired approvals without a scheduled job' do
    action.update!(created_at: 6.minutes.ago)
    Captain::Copilot::RecoverRunsJob.perform_now
    expect(action.reload).to be_expired
    expect(turn.reload).to be_queued
  end
end
