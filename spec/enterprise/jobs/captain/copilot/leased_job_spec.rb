require 'rails_helper'

RSpec.describe Captain::Copilot::LeasedJob do
  let(:thread) { create(:captain_copilot_thread) }
  let(:run) { CopilotRun::Turn.create!(account: thread.account, user: thread.user, copilot_thread: thread) }

  before do
    stub_const('CopilotLeaseTestJob', Class.new(ApplicationJob) do
      include Captain::Copilot::LeasedJob

      def perform(run_id, watched_token = nil)
        claim(CopilotRun.find(run_id), watched_token)
      end
    end)
  end

  it 'schedules one watchdog with the claimed token' do
    expect do
      CopilotLeaseTestJob.perform_now(run.id)
    end.to have_enqueued_job(CopilotLeaseTestJob).with(run.id, anything)
    expect(run.reload).to be_running
  end

  it 'does not schedule another watchdog for an unrelated worker' do
    run.claim

    expect do
      CopilotLeaseTestJob.perform_now(run.id, 'old-token')
    end.not_to have_enqueued_job
  end

  it 'renews the same watchdog chain while its lease is held' do
    token = run.claim

    expect do
      CopilotLeaseTestJob.perform_now(run.id, token)
    end.to have_enqueued_job(CopilotLeaseTestJob).with(run.id, token)
  end
end
