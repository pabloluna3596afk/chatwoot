require 'rails_helper'

RSpec.describe Captain::Copilot::ReviewService do
  let(:account) { create(:account) }
  let(:user) { create(:user, account: account, role: :administrator) }
  let(:thread) { create(:captain_copilot_thread, account: account, user: user) }
  let(:message) { create(:captain_copilot_message, account: account, copilot_thread: thread) }
  let(:turn) { CopilotRun::Turn.create!(account: account, user: user, copilot_thread: thread, copilot_message: message) }
  let(:collection) do
    CopilotRun::Collection.create!(account: account, user: user, copilot_thread: thread, status: :completed,
                                   context: { resource: 'conversations', selected_ids: [], filters: {}, as_of: 1.minute.from_now.iso8601 })
  end
  let(:review) do
    CopilotRun::Review.create!(account: account, user: user, copilot_thread: thread, source_run: collection, status: :queued,
                               copilot_tool_call: turn.tool_calls.create!(call_id: 'review-1', name: 'review_conversations'),
                               context: { request: 'Why were these rated low?', criteria: 'Why the rating was low', turn_start: 0,
                                          turn_limit: 10, turn_start_matched: 0, turn_start_failed: 0 })
  end
  let(:service) { described_class.new(review) }
  let(:row) do
    { 'matched' => true, 'needs_more_history' => true, 'category' => 'No reply', 'reason' => 'Nobody answered',
      'evidence_message_ids' => [1] }
  end

  before do
    InstallationConfig.find_or_create_by(name: 'CAPTAIN_OPEN_AI_API_KEY') { |config| config.value = 'test-key' }
  end

  it 'keeps the result when the reviewer saw the whole conversation but asked for more history' do
    whole = { history_truncated: false, messages: [{ id: 1, content_truncated: false }] }

    expect(service.send(:parse_result, row, whole, true)).to include(status: :reviewed, matched: true, category: 'No reply')
  end

  it 'reads more history when messages were left out' do
    cut = { history_truncated: true, messages: [{ id: 1, content_truncated: false }] }

    expect(service.send(:parse_result, row, cut, false)).to include(status: :needs_more_history, matched: false)
  end

  it 'reports truncated text even when no messages were omitted' do
    cut = { history_truncated: false, messages: [{ id: 1, content_truncated: true }] }

    expect(service.send(:parse_result, row.merge('needs_more_history' => false), cut, true))
      .to include(status: :reviewed, history_truncated: true)
  end

  it 'reads authorized private notes while excluding deleted, forwarded, activity and newer messages' do
    conversation = create(:conversation, account: account)
    note = create(:message, conversation: conversation, message_type: :outgoing, private: true, sender: user, content: 'Billing note')
    create(:message, conversation: conversation, message_type: :activity)
    create(:message, conversation: conversation, message_type: :incoming, content_attributes: { deleted: true })
    create(:message, conversation: conversation, message_type: :incoming, content_attributes: { forwarded_message_id: 99 })
    create(:message, conversation: conversation, message_type: :incoming, created_at: 2.minutes.from_now)

    evidence = service.send(:conversation_for_review, conversation, false)

    expect(evidence[:messages].pluck(:id)).to eq([note.id])
    expect(evidence[:messages].sole).to include(private: true, sender: 'agent')
  end

  it 'marks omitted history and allows the deep pass to read more messages' do
    conversation = create(:conversation, account: account)
    create_list(:message, 12, conversation: conversation, message_type: :incoming)

    expect(service.send(:conversation_for_review, conversation, false)).to include(history_truncated: true, omitted_messages: 4)
    expect(service.send(:conversation_for_review, conversation, true)).to include(history_truncated: false, omitted_messages: 0)
  end

  it 'rejects evidence from a message the reviewer never read' do
    whole = { history_truncated: false, messages: [{ id: 2, content_truncated: false }] }

    expect { service.send(:parse_result, row, whole, true) }.to raise_error(ArgumentError, /Evidence IDs must come from/)
  end

  it 'does not send categories from conversations whose access was revoked' do
    conversation = create(:conversation, account: account)
    review.findings.create!(conversation_id: conversation.id, status: :reviewed, category: 'Private billing issue')
    expect(service.send(:known_categories)).to eq(['Private billing issue'])
    account.account_users.find_by!(user: user).destroy!

    expect(service.send(:known_categories)).to be_nil
  end
end
