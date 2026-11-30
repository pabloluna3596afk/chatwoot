require 'rails_helper'

RSpec.describe 'Copilot action concurrency' do # rubocop:disable RSpec/DescribeClass
  self.use_transactional_tests = false
  include_context 'with an empty database after the example'

  let!(:account) { create(:account) }
  let!(:user) { create(:user, :administrator, account: account) }
  let!(:thread) { create(:captain_copilot_thread, account: account, user: user) }
  let!(:message) { create(:captain_copilot_message, copilot_thread: thread) }
  let!(:turn) { CopilotRun::Turn.create!(account: account, user: user, copilot_thread: thread, copilot_message: message) }
  let!(:call) { turn.tool_calls.create!(call_id: 'act', name: 'act') }
  let!(:conversation) { create(:conversation, account: account) }
  let!(:label) { create(:label, account: account) }
  let!(:card) { thread.copilot_messages.create!(message_type: :assistant_approval, message: { approval: { status: 'awaiting_approval' } }) }
  let!(:action) do
    CopilotRun::Action.create!(account: account, user: user, copilot_thread: thread, copilot_tool_call: call, status: :awaiting_approval,
                               context: { action: 'add_labels', arguments: { labels: [label.title] }, target_ids: [conversation.id],
                                          approval_message_id: card.id })
  end

  before do
    account.enable_features!('captain_integration')
    put_account_on_plan(account, captain_copilot_responses: 1)
    Captain::Copilot::RunUsage.new(turn).reserve!(lease_token: turn.claim)
    turn.release!(:awaiting_background_run)
  end

  it 'serializes approve/reject/stop and duplicate workers on independent PostgreSQL connections' do
    ready = Queue.new
    start = Queue.new
    workers = %i[approve reject stop apply].map do |operation|
      Thread.new do
        ActiveRecord::Base.connection_pool.with_connection do
          current = CopilotRun::Action.find(action.id)
          ready << true
          start.pop
          case operation
          when :approve then current.approve
          when :reject then current.reject('Rejected')
          when :stop then CopilotThread.find(thread.id).stop
          when :apply then Captain::Copilot::ActionJob.perform_now(current.id)
          end
        end
      end
    end
    4.times { ready.pop }
    4.times { start << true }
    workers.each(&:value)
    Captain::Copilot::ActionJob.perform_now(action.id)

    expect(turn.reload).to be_incomplete
    expect(action.reload.status).to be_in(%w[rejected incomplete completed])
    expect(action.action_items.count).to be <= 1
    applied = action.action_items.applied.exists?
    expect(conversation.reload.label_list.include?(label.title)).to eq(applied)
    expect(turn.context['usage_state']).to eq(applied ? 'finalized' : 'released')
    expect(account.current_usage_period.copilot_responses_consumed).to eq(applied ? 1 : 0)
    expect(AiUsageReservation.where(released_at: nil)).to be_empty
  ensure
    workers&.each { |worker| worker.kill if worker.alive? }
  end

  it 'creates a single public reply and mutation receipt with duplicate workers on real PostgreSQL' do
    action.update!(context: action.context.merge('action' => 'send_reply', 'arguments' => { 'content' => 'Approved reply' }))
    action.update!(context: action.context.merge('proposal_values' => action.action.proposal_values(action.target_ids)))
    action.approve
    ready = Queue.new
    start = Queue.new
    workers = Array.new(2) do
      Thread.new do
        ActiveRecord::Base.connection_pool.with_connection do
          ready << true
          start.pop
          Captain::Copilot::ActionJob.perform_now(action.id)
        end
      end
    end
    2.times { ready.pop }
    2.times { start << true }
    workers.each(&:value)
    Captain::Copilot::ActionJob.perform_now(action.id)
    expect(conversation.messages.outgoing.sole).to have_attributes(content: 'Approved reply', sender: user)
    expect(action.action_items.sole).to be_applied
    expect(action.reload).to be_completed
    turn.stop
    expect(turn.reload.context['usage_state']).to eq('finalized')
    expect(account.current_usage_period.copilot_responses_consumed).to eq(1)
  ensure
    workers&.each { |worker| worker.kill if worker.alive? }
  end

  it 'puts exactly one approval job in real Redis and never enqueues before commit' do
    require 'sidekiq/api'
    previous_adapter = Captain::Copilot::ActionJob.queue_adapter
    Captain::Copilot::ActionJob.queue_adapter = :sidekiq
    queued = []
    Sidekiq::Testing.disable! do
      Sidekiq::Queue.new('default').each do |job|
        job.delete if job.args.first['job_class'] == 'Captain::Copilot::ActionJob'
      end
      ActiveRecord::Base.transaction do
        action.approve
        expect(Sidekiq::Queue.new('default').any? do |job|
          job.args.first['job_class'] == 'Captain::Copilot::ActionJob'
        end).to be(false)
      end
      action.approve
      queued = Sidekiq::Queue.new('default').select do |job|
        job.args.first['job_class'] == 'Captain::Copilot::ActionJob' && job.args.first['arguments'] == [action.id]
      end
      expect(queued.size).to eq(1)
    end
  ensure
    queued&.each(&:delete)
    Captain::Copilot::ActionJob.queue_adapter = previous_adapter
  end
end
