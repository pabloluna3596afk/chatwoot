require 'rails_helper'
require 'timeout'

RSpec.describe 'Copilot provider lock measurements', :real_redis do # rubocop:disable RSpec/DescribeClass
  self.use_transactional_tests = false
  include_context 'with an empty database after the example'

  let(:provider_delay) { 0.4 }

  let!(:account) { create(:account) }
  let!(:thread) { create(:captain_copilot_thread, account: account, user: create(:user, :administrator, account: account)) }
  let!(:message) { create(:captain_copilot_message, copilot_thread: thread) }
  let!(:turn) { CopilotRun::Turn.create!(account: account, user: thread.user, copilot_thread: thread, copilot_message: message) }
  let!(:conversation) { create(:conversation, account: account) }
  let!(:collection) do
    CopilotRun::Collection.create!(account: account, user: thread.user, copilot_thread: thread, status: :completed,
                                   context: { resource: 'conversations', selected_ids: [conversation.id], filters: {}, as_of: Time.current.iso8601 })
  end
  let!(:call) { turn.tool_calls.create!(call_id: 'measurement', name: 'review_conversations') }
  let!(:review) do
    CopilotRun::Review.create!(account: account, user: thread.user, copilot_thread: thread, source_run: collection,
                               copilot_tool_call: call, criteria: 'Billing', question: 'Billing?', turn_start: 0, turn_limit: 300)
  end
  let(:locks) { { thread: thread, turn: turn, run: review, account: account } }
  let(:measurement) { {} }
  let(:clock) { -> { Process.clock_gettime(Process::CLOCK_MONOTONIC) } }

  before do
    account.enable_features!('captain_integration')
    put_account_on_plan(account, captain_copilot_responses: 1)
    Captain::Copilot::RunUsage.new(turn).reserve!(lease_token: turn.claim)
  end

  # NOWAIT probes use a different connection and release every successfully acquired lock immediately.
  def held_locks
    expect(Redis.new(Redis::Config.app).ping).to eq('PONG')
    Thread.new do
      ActiveRecord::Base.connection_pool.with_connection do
        locks.transform_values do |record|
          record.class.transaction(requires_new: true) { record.class.lock('FOR UPDATE NOWAIT').find(record.id) }
          false
        rescue ActiveRecord::LockWaitTimeout
          true
        end
      end
    end.value
  end

  def slow_provider(expected_locks)
    expect(held_locks).to eq(expected_locks)
    expect(ActiveRecord::Base.connection.transaction_open?).to be(true)
    wait_for_blocked_stop(start_stop)
    provider_started = clock.call
    sleep provider_delay
    measurement[:provider_seconds] = clock.call - provider_started
  end

  def start_stop
    started = Queue.new
    measurement[:stopper] = Thread.new do
      ActiveRecord::Base.connection_pool.with_connection do |connection|
        started << connection.select_value('SELECT pg_backend_pid()')
        before = clock.call
        CopilotThread.find(thread.id).stop
        clock.call - before
      end
    end
    started.pop
  end

  def wait_for_blocked_stop(pid)
    Timeout.timeout(5) do
      loop do
        break if ActiveRecord::Base.connection.select_value("SELECT wait_event_type FROM pg_stat_activity WHERE pid = #{Integer(pid)}") == 'Lock'

        sleep 0.01
      end
    end
  end

  def verify_measurement
    wait = Timeout.timeout(5) { measurement.fetch(:stopper).value }
    data = { example: RSpec.current_example.description, provider_seconds: measurement.fetch(:provider_seconds), stop_seconds: wait }
    puts "R02_LOCK_MEASUREMENT #{data.to_json}" # rubocop:disable Rails/Output -- Reproducible benchmark evidence.
    expect(wait).to be >= provider_delay
    expect(turn.reload).to be_incomplete
    expect(account.current_usage_period.copilot_responses_consumed).to eq(0)
  end

  after { measurement[:stopper]&.kill }

  it 'holds turn and review, but not thread or account, during the review provider call' do
    turn.release!(:awaiting_background_run)
    review.update!(status: :reviewing, context: review.context.merge('pending_ids' => [conversation.id], 'batch_token' => 'epoch'))
    service = Captain::Copilot::ReviewService.new(review)
    chat = instance_double(RubyLLM::Chat)
    allow(Captain::Copilot::ReviewService).to receive(:new).and_return(service)
    allow(service).to receive(:build_chat).and_return(chat)
    allow(chat).to receive(:ask) do
      slow_provider(thread: false, turn: true, run: true, account: false)
      instance_double(RubyLLM::Message,
                      content: { matched: false, needs_more_history: false, category: 'Other', reason: 'No billing evidence',
                                 evidence_message_ids: [] }.to_json)
    end

    Captain::Copilot::ReviewConversationJob.perform_now(review.id, conversation.id, 'epoch')

    expect(review.findings.count).to eq(1)
    verify_measurement
  end

  it 'holds turn and review, but not thread or account, during the screening provider call' do
    turn.release!(:awaiting_background_run)
    token = review.claim
    allow(Captain::JevClient).to receive(:api_key).and_return('test-jev')
    stub_request(:post, Captain::JevClient.endpoint).to_return do
      slow_provider(thread: false, turn: true, run: true, account: false)
      { status: 200, body: { answers: { match: { noul: 0.9 } }, usage: { cost: 0.0001 } }.to_json }
    end

    Captain::Copilot::ScreeningService.new(review, token).screen([conversation])

    expect(review.findings.count).to eq(1)
    verify_measurement
  end

  it 'holds thread and turn, but not the child or account, while a tool waits on its provider' do
    token = turn.lease_token
    service = Captain::Copilot::TurnService.new(turn, token)
    read_call = turn.tool_calls.create!(call_id: 'read', name: 'list_labels')
    service.instance_variable_set(:@tool_call, read_call)
    tool = Captain::Tools::Copilot::ListLabelsService.new(thread.assistant, user: thread.user)
    provider = lambda do |**|
      slow_provider(thread: true, turn: true, run: false, account: false)
      { labels: [] }
    end

    expect(service.perform_tool(tool, provider, nil, {})).to eq(labels: [])
    verify_measurement
  end
end
