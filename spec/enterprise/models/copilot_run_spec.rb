require 'rails_helper'

RSpec.describe CopilotRun do
  let(:thread) { create(:captain_copilot_thread) }
  let(:run) { CopilotRun::Turn.create!(account: thread.account, user: thread.user, copilot_thread: thread) }

  it 'claims exclusively, takes over expired leases and rejects the previous worker' do
    original = run.claim
    expect(described_class.find(run.id).claim).to be_nil
    run.update!(lease_until: 1.second.ago)
    replacement = run.claim

    expect(replacement).not_to eq(original)
    expect(run).to be_taken_over
    expect { run.with_lease(original) { run.update!(attempts: 99) } }.to(raise_error do |error|
      expect(error.class.name).to eq('Captain::Copilot::LeaseLostError')
    end)
    expect { run.with_lease(replacement) { run.update!(attempts: 1) } }.not_to raise_error
    expect(run.reload.attempts).to eq(1)
  end

  it 'stores all STI types as data without scheduling workflow jobs' do
    thread
    expect do
      run
      collection = thread.copilot_runs.create!(type: 'CopilotRun::Collection', account: thread.account, user: thread.user,
                                               status: :completed, context: { resource: 'conversations', as_of: Time.current.iso8601 })
      tool = run.tool_calls.create!(call_id: 'review-1', name: 'review_conversations')
      thread.copilot_runs.create!(type: 'CopilotRun::Review', account: thread.account, user: thread.user,
                                  copilot_tool_call: tool, source_run: collection,
                                  context: { criteria: 'Find problems', turn_start: 0, turn_limit: 1 })
      thread.copilot_runs.create!(type: 'CopilotRun::Action', account: thread.account, user: thread.user,
                                  status: :awaiting_approval, context: { action: 'add_labels', target_ids: [1] })
    end.not_to have_enqueued_job

    expect(thread.copilot_runs.reload.map { |record| record.class.name }).to contain_exactly(
      'CopilotRun::Turn', 'CopilotRun::Collection', 'CopilotRun::Review', 'CopilotRun::Action'
    )
  end

  it 'keeps historical messages without runs and enqueues a durable turn for a new message' do
    historical = create(:captain_copilot_message, copilot_thread: thread)
    message = create(:captain_copilot_message, copilot_thread: thread)

    expect do
      message.enqueue_turn(nil, thread.user_id)
    end.to have_enqueued_job(Captain::Copilot::TurnJob)
    expect(message.reload.copilot_run).to have_attributes(copilot_thread: thread, copilot_message: message)
    expect(historical.reload.copilot_run).to be_nil
    expect(Captain::Copilot::ResponseJob).not_to have_been_enqueued
  end

  it 'scopes saved sets to their account, user and thread' do
    collection = thread.copilot_runs.create!(type: 'CopilotRun::Collection', account: thread.account, user: thread.user,
                                             status: :completed, context: { resource: 'conversations', as_of: Time.current.iso8601 })
    other = create(:captain_copilot_thread)

    expect(thread.saved_set(collection.id)).to eq(collection)
    expect { other.saved_set(collection.id) }.to raise_error(ActiveRecord::RecordNotFound)
  end
end
