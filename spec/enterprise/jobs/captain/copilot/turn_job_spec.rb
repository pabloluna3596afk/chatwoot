require 'rails_helper'

RSpec.describe Captain::Copilot::TurnJob do
  let(:thread) { create(:captain_copilot_thread) }
  let(:account) { thread.account }
  let(:message) { create(:captain_copilot_message, copilot_thread: thread) }
  let(:run) { CopilotRun::Turn.create!(account: account, user: thread.user, copilot_thread: thread, copilot_message: message) }

  before do
    account.enable_features!('captain_integration')
    put_account_on_plan(account, captain_copilot_responses: 1)
  end

  it 'recovers an expired worker, releases its durable receipt once and unblocks the next turn' do
    token = run.claim
    Captain::Copilot::RunUsage.new(run).reserve!(lease_token: token)
    run.update!(lease_until: 1.second.ago, attempts: 2)
    expect(Captain::Copilot::TurnService).not_to receive(:new)

    described_class.perform_now(run.id)
    2.times { Captain::Copilot::RecoverRunsJob.perform_now }

    expect(run.reload).to be_failed
    expect(run.context['usage_state']).to eq('released')
    expect(account.current_usage_period.copilot_responses_consumed).to eq(0)
    expect(thread.copilot_messages.assistant.count).to eq(1)
    next_message = create(:captain_copilot_message, copilot_thread: thread)
    next_run = CopilotRun::Turn.create!(account: account, user: thread.user, copilot_thread: thread, copilot_message: next_message)
    expect(next_run.behind_earlier_turn?).to be(false)
    expect(Captain::Copilot::RunUsage.new(next_run).reserve!(lease_token: next_run.claim)).to be(true)
  end

  it 'keeps a single receipt across retries and never calls an already stopped run' do
    service = instance_double(Captain::Copilot::TurnService)
    allow(Captain::Copilot::TurnService).to receive(:new).and_return(service)
    allow(service).to receive(:generate_response) do
      current = run.reload
      Captain::Copilot::RunUsage.new(current).reserve!(lease_token: current.lease_token)
      raise Timeout::Error
    end

    2.times { described_class.perform_now(run.id) }
    expect(AiUsageReservation.where(reservation_id: run.reload.context['reservation_id']).count).to eq(1)
    thread.stop
    described_class.perform_now(run.id)
    expect(service).to have_received(:generate_response).twice
    expect(run.reload.context['usage_state']).to eq('released')
  end
end
