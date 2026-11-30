require 'rails_helper'

RSpec.describe Captain::Copilot::RecoverRunsJob do
  let(:thread) { create(:captain_copilot_thread) }
  let(:account) { thread.account }
  let(:message) { create(:captain_copilot_message, copilot_thread: thread) }
  let(:run) { CopilotRun::Turn.create!(account: account, user: thread.user, copilot_thread: thread, copilot_message: message) }

  before do
    account.enable_features!('captain_integration')
    put_account_on_plan(account, captain_copilot_responses: 1)
  end

  it 'reconciles terminal receipts idempotently after a crashed settlement' do
    Captain::Copilot::RunUsage.new(run).reserve!(lease_token: run.claim)
    run.release!(:incomplete)

    2.times { described_class.perform_now }

    expect(run.reload.context['usage_state']).to eq('released')
    expect(account.current_usage_period.copilot_responses_consumed).to eq(0)
  end

  it 'recovers lost enqueues but leaves a live lease alone' do
    run.update!(updated_at: 6.minutes.ago)
    expect { described_class.perform_now }.to have_enqueued_job(Captain::Copilot::TurnJob).with(run.id)
    run.claim
    run.update!(updated_at: 6.minutes.ago)
    expect { described_class.perform_now }.not_to have_enqueued_job(Captain::Copilot::TurnJob)
  end
end
