require 'rails_helper'

RSpec.describe Captain::Tools::Copilot::ReviewConversationsService do
  let(:account) { create(:account) }
  let(:admin) { create(:user, :administrator, account: account) }
  let(:thread) { create(:captain_copilot_thread, account: account, user: admin) }
  let(:message) { create(:captain_copilot_message, account: account, copilot_thread: thread) }
  let(:turn) { CopilotRun::Turn.create!(account: account, user: admin, copilot_thread: thread, copilot_message: message) }
  let(:collection) do
    CopilotRun::Collection.create!(account: account, user: admin, copilot_thread: thread, status: :completed,
                                   context: { resource: 'conversations', selected_ids: [1, 2], filters: {}, as_of: Time.current.iso8601 })
  end
  let(:tool) do
    described_class.new(thread.assistant, user: admin, run: turn, lease_token: turn.claim)
                   .tap { |review_tool| review_tool.tool_call = turn.tool_calls.create!(call_id: 'review-1', name: 'review_conversations') }
  end

  it 'gives every review of the collection the same reference' do
    tool.execute(collection_id: collection.id, criteria: 'Is the question answered by an article?', reference: 'Billing FAQ: plans and prices')

    prompt = JSON.parse(Captain::Copilot::ReviewService.new(CopilotRun::Review.last).send(:review_prompt, {}))
    expect(prompt).to include('reference' => 'Billing FAQ: plans and prices')
  end

  it 'rejects an empty reference' do
    expect do
      tool.execute(collection_id: collection.id, criteria: 'Is the question answered by an article?',
                   reference: '')
    end.to raise_error(ArgumentError, /Reference must be a nonempty string/)
  end

  it 'enforces 300 across reviews and allows a later user turn to continue without repeating finished findings' do
    collection.update!(context: collection.context.merge('selected_ids' => (1..301).to_a))
    tool.execute(collection_id: collection.id, criteria: 'Billing')
    review = tool.tool_call.reload.background_run
    expect(review.turn_limit).to eq(300)
    # A completed 300-row batch is persisted, without making 300 provider requests in the fixture.
    (1..300).each do |id|
      review.findings.create!(conversation_id: id, status: 'reviewed', matched: true)
    end
    review.update!(status: :incomplete)
    expect { turn.review_budget! }.to raise_error(ArgumentError, /already reviewed 300/)
    another_call = turn.tool_calls.create!(call_id: 'continue-same-turn', name: 'continue_review')
    expect { review.continue_review(another_call) }.to raise_error(ArgumentError, /Ask the agent/)
    turn.release!(:completed)
    next_message = create(:captain_copilot_message, copilot_thread: thread)
    next_turn = CopilotRun::Turn.create!(account: account, user: admin, copilot_thread: thread, copilot_message: next_message)
    next_call = next_turn.tool_calls.create!(call_id: 'continue-next-turn', name: 'continue_review')

    2.times { review.continue_review(next_call) }

    expect(review).to have_attributes(turn_start: 300, turn_limit: 600)
    expect(review.remaining_ids).to eq([301])
    expect(review.findings.reviewed.count).to eq(300)
    expect(review.turn).to eq(next_turn)
  end
end
