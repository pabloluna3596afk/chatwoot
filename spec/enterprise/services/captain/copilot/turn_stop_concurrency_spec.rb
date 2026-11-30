require 'rails_helper'

RSpec.describe 'Copilot stop and finish concurrency' do # rubocop:disable RSpec/DescribeClass
  self.use_transactional_tests = false
  include_context 'with an empty database after the example'

  let!(:account) { create(:account) }
  let!(:thread) { create(:captain_copilot_thread, account: account, user: create(:user, :administrator, account: account)) }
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

  it 'serializes duplicate review jobs against stop on independent PostgreSQL connections' do
    conversation = create(:conversation, account: account)
    collection = CopilotRun::Collection.create!(account: account, user: thread.user, copilot_thread: thread, status: :completed,
                                                context: { resource: 'conversations', selected_ids: [conversation.id], filters: {},
                                                           as_of: Time.current.iso8601 })
    token = run.claim
    Captain::Copilot::RunUsage.new(run).reserve!(lease_token: token)
    run.release!(:awaiting_background_run)
    call = run.tool_calls.create!(call_id: 'review', name: 'review_conversations')
    review = CopilotRun::Review.create!(account: account, user: thread.user, copilot_thread: thread, source_run: collection,
                                        copilot_tool_call: call, status: :reviewing,
                                        context: { criteria: 'Billing', turn_start: 0, turn_limit: 300,
                                                   pending_ids: [conversation.id], batch_token: 'epoch' })
    reviewer = instance_double(Captain::Copilot::ReviewService)
    allow(Captain::Copilot::ReviewService).to receive(:new).and_return(reviewer)
    allow(reviewer).to receive(:review).and_return(status: :reviewed, matched: true, category: 'Billing', reason: 'Invoice')
    ready = Queue.new
    start = Queue.new
    workers = %i[review review stop].map do |operation|
      Thread.new do
        ActiveRecord::Base.connection_pool.with_connection do
          ready << true
          start.pop
          if operation == :stop
            CopilotThread.find(thread.id).stop
          else
            Captain::Copilot::ReviewConversationJob.perform_now(review.id, conversation.id, 'epoch')
          end
        end
      end
    end
    3.times { ready.pop }
    3.times { start << true }
    workers.each(&:value)

    expect(run.reload).to have_attributes(status: 'incomplete', context: include('usage_state' => 'released'))
    expect(review.reload).to have_attributes(status: 'incomplete', pending_ids: [])
    expect(review.findings.reviewed.count).to be <= 1
    expect(reviewer).to have_received(:review).at_most(:once)
    expect(account.current_usage_period.copilot_responses_consumed).to eq(0)
  ensure
    workers&.each { |worker| worker.kill if worker.alive? }
  end

  it 'commits each screening result before the next call and keeps it after a worker crash' do
    conversations = create_list(:conversation, 2, account: account)
    collection = CopilotRun::Collection.create!(account: account, user: thread.user, copilot_thread: thread, status: :completed,
                                                context: { resource: 'conversations', selected_ids: conversations.map(&:id), filters: {},
                                                           as_of: Time.current.iso8601 })
    Captain::Copilot::RunUsage.new(run).reserve!(lease_token: run.claim)
    run.release!(:awaiting_background_run)
    call = run.tool_calls.create!(call_id: 'screening', name: 'review_conversations')
    review = CopilotRun::Review.create!(account: account, user: thread.user, copilot_thread: thread, source_run: collection,
                                        copilot_tool_call: call, criteria: 'Billing', question: 'Billing?', turn_start: 0, turn_limit: 300)
    allow(Captain::JevClient).to receive(:api_key).and_return('test-jev')
    response = { answers: { match: { noul: 0.9 } }, usage: { cost: 0.0001 } }.to_json
    crashed = Class.new(Exception) # rubocop:disable Lint/InheritException -- Simulate process death, bypassing job error handlers.
    calls = 0
    stub_request(:post, Captain::JevClient.endpoint).to_return do
      calls += 1
      if calls == 2
        # A separate connection must see the first score and usage before this request finishes.
        committed = Thread.new do
          ActiveRecord::Base.connection_pool.with_connection do
            [CopilotReviewFinding.where(copilot_run: review).count, AiUsageEvent.where(account: account).count]
          end
        end.value
        expect(committed).to eq([1, 1])
        raise crashed
      end
      { status: 200, body: response }
    end

    expect { Captain::Copilot::ReviewJob.perform_now(review.id) }.to raise_error(crashed)
    expect(review.findings.sole.conversation_id).to eq(conversations.first.id)
    travel(3.minutes) { Captain::Copilot::ReviewJob.perform_now(review.id) }
    Captain::Copilot::ReviewJob.perform_now(review.id)

    expect(calls).to eq(3)
    expect([review.findings.count, AiUsageEvent.where(account: account).count]).to eq([2, 2])
    expect(account.current_usage_period.copilot_responses_consumed).to eq(1)
    expect(run.reload.context['usage_state']).to eq('reserved')
  end
end
