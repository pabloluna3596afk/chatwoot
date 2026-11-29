require 'rails_helper'

RSpec.describe Captain::Copilot::RunUsage do
  self.use_transactional_tests = false

  include_context 'with an empty database after the example'

  let!(:account) { create(:account) }
  let!(:thread) { create(:captain_copilot_thread, account: account) }

  before do
    put_account_on_plan(account, captain_copilot_responses: 1)
    account.enable_features!('captain_integration')
  end

  it 'admits only one of two turns contending for the last unit on independent connections' do
    runs = Array.new(2) { CopilotRun::Turn.create!(account: account, user: thread.user, copilot_thread: thread) }
    tokens = runs.map(&:claim)
    ready = Queue.new
    start = Queue.new
    workers = runs.each_with_index.map do |run, index|
      Thread.new do
        ActiveRecord::Base.connection_pool.with_connection do
          ready << true
          start.pop
          described_class.new(CopilotRun.find(run.id)).reserve!(lease_token: tokens[index])
        rescue StandardError => e
          # Concurrent autoloading can replace exception class objects.
          raise unless e.class.name == 'Captain::Copilot::LimitExceededError' # rubocop:disable Style/ClassEqualityComparison

          false
        end
      end
    end
    2.times { ready.pop }
    2.times { start << true }

    expect(workers.map(&:value).count(true)).to eq(1)
    winner = runs.map(&:reload).find { |run| run.context['usage_state'] == 'reserved' }
    expect(winner.ensure_can_continue!).to be(true)
    expect(account.reload.copilot_responses_available?).to be(false)
    expect(AiUsageReservation.count).to eq(1)
    expect(account.current_usage_period.copilot_responses_consumed).to eq(1)
  ensure
    workers&.each { |worker| worker.kill if worker.alive? }
  end

  it 'serializes finalize against release with the turn lock before the shared account lock' do
    run = CopilotRun::Turn.create!(account: account, user: thread.user, copilot_thread: thread)
    token = run.claim
    described_class.new(run).reserve!(lease_token: token)
    ready = Queue.new
    start = Queue.new
    workers = %i[finalize! release!].map do |operation|
      Thread.new do
        ActiveRecord::Base.connection_pool.with_connection do
          ready << true
          start.pop
          described_class.new(CopilotRun.find(run.id)).public_send(operation, lease_token: token)
        end
      end
    end
    2.times { ready.pop }
    2.times { start << true }

    expect(workers.map(&:value).count(true)).to eq(1)
    state = run.reload.context['usage_state']
    expect(state).to be_in(%w[finalized released])
    expect(account.current_usage_period.copilot_responses_consumed).to eq(state == 'finalized' ? 1 : 0)
    expect(AiUsageReservation.where(released_at: nil)).to be_empty
  ensure
    workers&.each { |worker| worker.kill if worker.alive? }
  end
end
