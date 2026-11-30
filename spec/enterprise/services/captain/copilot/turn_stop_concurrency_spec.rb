require 'rails_helper'

RSpec.describe 'Copilot stop and finish concurrency' do # rubocop:disable RSpec/DescribeClass
  self.use_transactional_tests = false
  include_context 'with an empty database after the example'

  let!(:account) { create(:account) }
  let!(:thread) { create(:captain_copilot_thread, account: account) }
  let!(:message) { create(:captain_copilot_message, copilot_thread: thread) }
  let!(:run) { CopilotRun::Turn.create!(account: account, user: thread.user, copilot_thread: thread, copilot_message: message) }

  before do
    account.enable_features!('captain_integration')
    put_account_on_plan(account, captain_copilot_responses: 1)
  end

  it 'serializes stop against a committed useful answer on independent PostgreSQL connections' do
    token = run.claim
    Captain::Copilot::RunUsage.new(run).reserve!(lease_token: token)
    ready = Queue.new
    start = Queue.new
    workers = %i[finish stop].map do |operation|
      Thread.new do
        ActiveRecord::Base.connection_pool.with_connection do
          current = CopilotRun::Turn.find(run.id)
          ready << true
          start.pop
          if operation == :stop
            CopilotThread.find(thread.id).stop
          else
            Captain::Copilot::RunUsage.new(current).finalize!(lease_token: token) do
              current.copilot_thread.copilot_messages.create!(message_type: :assistant, message: { content: 'Useful', run_id: current.id })
              current.release!(:completed)
            end
          end
        rescue StandardError => e
          raise unless e.class.name == 'Captain::Copilot::LeaseLostError' # rubocop:disable Style/ClassEqualityComparison
        end
      end
    end
    2.times { ready.pop }
    2.times { start << true }
    workers.each(&:value)

    state = run.reload
    completed = state.completed?
    expect(state.status).to be_in(%w[completed incomplete])
    expect(state.context['usage_state']).to eq(completed ? 'finalized' : 'released')
    expect(thread.copilot_messages.assistant.count).to eq(completed ? 1 : 0)
    expect(account.current_usage_period.copilot_responses_consumed).to eq(completed ? 1 : 0)
    expect(AiUsageReservation.where(released_at: nil)).to be_empty
  ensure
    workers&.each { |worker| worker.kill if worker.alive? }
  end

  it 'enqueues after commit into real Redis and rolls back without leaving an orphan job' do
    require 'sidekiq/api'
    previous_adapter = Captain::Copilot::TurnJob.queue_adapter
    Captain::Copilot::TurnJob.queue_adapter = :sidekiq
    queued = nil
    rolled_back = create(:captain_copilot_message, copilot_thread: thread)
    Sidekiq::Testing.disable! do
      ActiveRecord::Base.transaction do
        rolled_back.enqueue_turn(nil, thread.user_id)
        expect(Sidekiq::Queue.new('default').any? { |job| job.args.first['job_class'] == 'Captain::Copilot::TurnJob' }).to be(false)
        raise ActiveRecord::Rollback
      end
      expect(rolled_back.reload.copilot_run).to be_nil
      committed = create(:captain_copilot_message, copilot_thread: thread)
      ActiveRecord::Base.transaction { committed.enqueue_turn(nil, thread.user_id) }
      queued = Sidekiq::Queue.new('default').find do |job|
        job.args.first['job_class'] == 'Captain::Copilot::TurnJob' && job.args.first['arguments'] == [committed.reload.copilot_run.id]
      end
      expect(queued).to be_present
    end
  ensure
    queued&.delete
    Captain::Copilot::TurnJob.queue_adapter = previous_adapter
  end
end
