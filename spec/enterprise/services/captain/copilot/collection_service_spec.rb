require 'rails_helper'

RSpec.describe Captain::Copilot::CollectionService do
  let(:account) { create(:account) }
  let(:admin) { create(:user, :administrator, account: account) }
  let(:inbox) { create(:inbox, account: account) }
  let(:thread) { create(:captain_copilot_thread, account: account, user: admin) }
  let(:message) { create(:captain_copilot_message, account: account, copilot_thread: thread) }
  let(:turn) { CopilotRun::Turn.create!(account: account, user: admin, copilot_thread: thread, copilot_message: message) }
  let(:token) { turn.claim }
  let!(:conversations) do
    (1..10).map { |day| create(:conversation, account: account, inbox: inbox, created_at: Time.utc(2023, 9, day, 10)) }
  end

  def collect(call_id = 'data-1', **arguments)
    described_class.new(turn, tool_call: turn.tool_calls.create!(call_id: call_id, name: 'get_data'), token: token).create(**arguments)
  end

  context 'when the agent belongs to the team but not the inbox' do
    let(:admin) { create(:user, account: account, role: :agent) }

    it 'excludes team conversations from the saved collection' do
      team = create(:team, account: account)
      create(:team_member, team: team, user: admin)
      conversations.first.update!(team: team)
      result = collect(resource: 'conversations', filters: {})

      expect(result).to include(total: 0, selected: 0)
      expect(CopilotRun::Collection.find(result[:collection_id]).selected_ids).to be_empty
    end
  end

  it 'samples records spread across the period, and counts and dates every match' do
    result = collect(resource: 'conversations', filters: { 'date_field' => 'created_at', 'sample' => 3 })

    expect(CopilotRun::Collection.find(result[:collection_id]).selected_ids).to eq(conversations.values_at(9, 6, 3).map(&:id))
    expect(result).to include(total: 10, selected: 3, dates: include(first: '2023-09-01T10:00:00Z', last: '2023-09-10T10:00:00Z'))
  end

  it 'matches any of a list of values for a column' do
    conversations.first(2).each(&:resolved!)
    conversations.third.pending!

    expect(collect(resource: 'conversations', filters: { 'status' => %w[open pending] })[:total]).to eq(8)
  end

  it 'refuses newest and sample together' do
    expect { collect(resource: 'conversations', filters: { 'newest' => 5, 'sample' => 3 }) }.to raise_error(ArgumentError, /not both/)
  end

  it 'starts from every record of a set larger than the saved IDs, because the set is rebuilt as a query' do
    conversations.each { |conversation| create(:message, conversation: conversation, account: account, inbox: inbox, message_type: :incoming) }
    stub_const('CopilotRun::MAX_SELECTION', 3)
    all = collect(resource: 'conversations', filters: {})

    messages = collect('data-2', resource: 'messages', filters: {}, from: all[:collection_id])
    linked = collect('data-3', resource: 'conversations', filters: {}, from: messages[:collection_id])

    expect(all).to include(total: 10, selected: 3, selection_truncated: true)
    expect(messages[:total]).to eq(10)
    expect(linked[:total]).to eq(10)
  end

  it 'starts from the records a set under the limit saved, not the ones its filters match now' do
    conversations.each { |conversation| create(:message, conversation: conversation, account: account, inbox: inbox, message_type: :incoming) }
    open = collect(resource: 'conversations', filters: { 'status' => 'open' })
    conversations.first(3).each(&:resolved!)

    messages = collect('data-2', resource: 'messages', filters: {}, from: open[:collection_id])

    expect(open[:total]).to eq(10)
    expect(messages[:total]).to eq(10)
  end

  it 'starts from the saved IDs of a set built from a review of a cut-off collection, while and after the review continues' do
    stub_const('CopilotRun::MAX_SELECTION', 3)
    all = CopilotRun::Collection.find(collect(resource: 'conversations', filters: {})[:collection_id])
    review = CopilotRun::Review.create!(account: account, user: admin, copilot_thread: thread, source_run: all, status: :completed,
                                        context: { criteria: 'Is this about billing?', turn_start: 0, turn_limit: 1 })
    review.findings.create!(conversation_id: all.selected_ids.first, status: :reviewed, matched: true)
    matched = collect('data-2', resource: 'conversations', filters: {}, from: review.id)
    review.update!(status: :queued)

    while_running = collect('data-3', resource: 'conversations', filters: {}, from: matched[:collection_id])
    review.findings.create!(conversation_id: all.selected_ids.second, status: :reviewed, matched: true)
    review.update!(status: :completed)
    after_more_matches = collect('data-4', resource: 'conversations', filters: {}, from: matched[:collection_id])

    expect(matched).to include(selected: 1, selection_truncated: false, source_incomplete: true)
    expect(while_running).to include(total: 1, selection_truncated: false, source_incomplete: true)
    expect(after_more_matches[:total]).to eq(1)
  end

  it 'refuses to start from a saved set the user can no longer read' do
    conversations.first.update!(campaign: create(:campaign, account: account))
    campaigns = collect(resource: 'campaigns', filters: {})
    admin.account_users.find_by(account: account).update!(role: :agent)

    expect { collect('data-2', resource: 'conversations', filters: {}, from: campaigns[:collection_id]) }
      .to raise_error(ArgumentError, 'Only administrators can read campaigns')
  end

  it 'keeps the conversations without labels' do
    conversations.first(2).each { |conversation| conversation.update!(label_list: ['billing']) }

    expect(collect(resource: 'conversations', filters: { 'empty' => ['labels'] })[:total]).to eq(8)
  end

  it 'starts from a set filtered by label' do
    conversations.first(2).each { |conversation| conversation.update!(label_list: ['billing']) }
    create(:message, conversation: conversations.first, account: account, inbox: inbox, message_type: :incoming)
    labelled = collect(resource: 'conversations', filters: { 'labels' => ['billing'] })

    messages = collect('data-2', resource: 'messages', filters: {}, from: labelled[:collection_id])

    expect(labelled[:total]).to eq(2)
    expect(messages[:total]).to eq(1)
  end

  it 'keeps only the records not linked to an excluded set, such as inboxes without members' do
    empty_inbox = create(:inbox, account: account)
    create(:inbox_member, user: admin, inbox: inbox)
    members = collect(resource: 'inbox_members', filters: {})

    result = collect('data-2', resource: 'inboxes', filters: {}, exclude_from: members[:collection_id])

    expect(CopilotRun::Collection.find(result[:collection_id]).selected_ids).to eq([empty_inbox.id])
  end

  it 'counts by period in the account time zone and names the zone' do
    account.update!(reporting_timezone: 'America/Los_Angeles')

    result = collect(resource: 'conversations', filters: { 'date_field' => 'created_at', 'since' => '2023-09-01T00:00:00Z',
                                                           'before' => '2023-09-04T00:00:00Z' }, group_by: 'day')

    expect(result[:time_zone]).to eq('America/Los_Angeles')
    expect(result[:aggregate][:groups].pluck(:group)).to eq(%w[2023-08-31 2023-09-01 2023-09-02 2023-09-03])
  end

  it 'reads a date without a time as the start of that day in the account time zone' do
    account.update!(reporting_timezone: 'Pacific/Pago_Pago')

    result = collect(resource: 'conversations', filters: { 'date_field' => 'created_at', 'since' => '2023-09-02', 'before' => '2023-09-04' })

    expect(result).to include(total: 2, dates: include(first: '2023-09-03T10:00:00Z', last: '2023-09-04T10:00:00Z'))
  end

  it 'selects the last N days as the reports pages count them, today included' do
    travel_to Time.utc(2023, 9, 5, 12) do
      result = collect(resource: 'conversations', filters: { 'date_field' => 'created_at', 'last_days' => 3 })

      expect(result).to include(total: 3, dates: include(first: '2023-09-03T10:00:00Z', last: '2023-09-05T10:00:00Z'))
    end
  end

  it 'stops a before later than now at now' do
    travel_to Time.utc(2023, 9, 5, 12) do
      result = collect(resource: 'conversations', filters: { 'date_field' => 'created_at', 'since' => '2023-09-04', 'before' => '2023-09-11' })

      expect(result[:total]).to eq(2)
    end
  end

  it 'isolates counting, filtering, pagination and saved sets across accounts and owners' do
    other_account = create(:account)
    foreign = create(:conversation, account: other_account, display_id: conversations.first.display_id)
    other_thread = create(:captain_copilot_thread, account: account, user: admin)
    other_user = create(:user, :administrator, account: account)
    other_owner_thread = create(:captain_copilot_thread, account: account, user: other_user)
    result = collect(resource: 'conversations', filters: {})
    saved = thread.saved_set(result[:collection_id])

    expect(result).to include(total: 10, selected: 10, selection_truncated: false, as_of: be_present)
    expect(saved.selected_ids).not_to include(foreign.id)
    expect(Captain::Copilot::ResultTable.new(saved).page(1)[:content]).not_to include("accounts/#{other_account.id}/")
    expect(Captain::Copilot::ResultTable.new(saved).page(2)[:content]).to include('No records on this page')
    expect { other_thread.saved_set(saved.id) }.to raise_error(ActiveRecord::RecordNotFound)
    expect { other_owner_thread.saved_set(saved.id) }.to raise_error(ActiveRecord::RecordNotFound)
    expect(collect('foreign-filter', resource: 'conversations', filters: { inbox_id: foreign.inbox_id })[:total]).to eq(0)
  end

  it 'revalidates conversation access when reading a saved selection' do
    result = collect(resource: 'conversations', filters: {})
    saved = thread.saved_set(result[:collection_id])
    admin.account_users.find_by!(account: account).destroy!

    expect(Captain::Copilot::Resources.records(saved)).to be_empty
    expect(Captain::Copilot::ResultTable.new(saved).page(1)[:content]).to include('No records on this page')
  end

  it 'draws a chart only on request and keeps its database values out of the model marker' do
    counted = collect(resource: 'conversations', filters: {}, group_by: 'status')
    charted = collect('chart', resource: 'conversations', filters: {}, group_by: 'status', chart: true)

    expect(counted).not_to have_key(:chart_data)
    expect(charted[:chart]).to match(/\[copilot-chart:\d+\]/)
    expect(charted[:chart_data].first[:series].first[:data]).to eq([10])
  end
end
