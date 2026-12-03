require 'rails_helper'

RSpec.describe Captain::Copilot::AttributeAnalytics do
  let(:account) { create(:account) }
  let(:user) { create(:user, :administrator, account: account) }
  let(:thread) { create(:captain_copilot_thread, account: account, user: user) }
  let(:turn) { CopilotRun::Turn.create!(account: account, user: user, copilot_thread: thread) }
  let(:token) { turn.claim }
  let(:call) { turn.tool_calls.create!(call_id: 'analytics', name: 'get_data', status: :running) }
  let(:definition) { create(:custom_attribute_definition, account: account, ai_eligible: true) }
  let(:query) do
    { 'resource' => 'conversations', 'filters' => {},
      'aggregate' => { 'measure' => 'sum', 'attribute' => { 'definition_id' => definition.id },
                       'group_by' => [{ 'definition_id' => definition.id }, { 'definition_id' => dimension.id }] } }
  end
  let(:dimension) { create(:custom_attribute_definition, account: account, attribute_display_type: :text, ai_eligible: true) }
  let(:service) { described_class.new(turn, tool_call: call, token: token) }
  let(:analytics) { call.reload.background_run }
  let(:statements) { [] }

  let(:sql_subscriber) do
    ActiveSupport::Notifications.subscribe('sql.active_record') { |*, event| statements << event[:sql] }
  end

  before do
    sql_subscriber
    put_account_on_plan(account, captain_copilot_responses: 2)
    account.enable_features!('captain_integration')
    Captain::Copilot::RunUsage.new(turn).reserve!(lease_token: token)
    create(:conversation, account: account).update!(custom_attributes: { definition.attribute_key => 2, dimension.attribute_key => 'USD' })
  end

  after { ActiveSupport::Notifications.unsubscribe(sql_subscriber) }

  it 'persists the canonical query and warns without executing aggregate SQL or reserving another unit' do
    service.create(query)
    expect(analytics).to be_a(CopilotRun::Analytics)
    expect(analytics.context.fetch('query')).to include(query)
    expect(analytics.approval_card.message['approval']).to include(
      'action' => 'attribute_analytics', 'values' => include('units' => 1),
      'query_summary' => include('dimensions' => [definition.attribute_display_name, dimension.attribute_display_name])
    )
    service.create(query.deep_merge('aggregate' => { 'measure' => 'count' }))
    expect(CopilotRun::Analytics.count).to eq(1)
    expect(account.current_usage_period.copilot_responses_consumed).to eq(1)
    expect(statements.grep(/SUM\(.*custom_attributes/i)).to be_empty
  end

  it 'adds raw presentation metadata without changing canonical filters, predicates or legacy display strings' do
    query['filters'] = { 'date_field' => 'created_at', 'since' => '2026-01-01' }
    query['aggregate']['predicates'] = [{ 'definition_id' => definition.id, 'operator' => 'gte', 'value' => 0 }]
    canonical = query.deep_dup

    service.create(query)

    card = analytics.approval_card.message['approval']
    expect(card['values']['resource']).to eq('conversations')
    expect(card['query_summary']).to include(
      'measure' => 'sum',
      'dimensions' => [definition.attribute_display_name, dimension.attribute_display_name],
      'filters' => ['Date field: created_at', 'Since: 2026-01-01', "#{definition.attribute_display_name}: Gte 0"],
      'filter_details' => [
        { 'key' => 'date_field', 'value' => 'created_at' },
        { 'key' => 'since', 'value' => '2026-01-01' },
        { 'label' => definition.attribute_display_name, 'operator' => 'gte', 'value' => 0 }
      ]
    )
    expect(analytics.context.fetch('query')).to include(canonical)
    expect(query).to eq(canonical)
    expect(account.current_usage_period.copilot_responses_consumed).to eq(1)
  end

  it 'executes the persisted query after explicit approval and charges exactly once even after job replay' do
    service.create(query)
    turn.release!(:awaiting_background_run)
    expect(analytics.approve).to be(true)
    expect(analytics.reload.approve).to be(false)
    2.times { Captain::Copilot::AnalyticsJob.perform_now(analytics.id) }
    expect(analytics.reload).to be_completed
    expect(analytics.context.dig('result', 'aggregate', 'groups')).to include(include('value' => '2'))
    expect(analytics.context['analytics_usage_state']).to eq('finalized')
    expect(account.current_usage_period.copilot_responses_consumed).to eq(2)
    expect(AiUsageReservation.count).to eq(1) # Only the parent turn remains reserved.
  end

  it 'does not run aggregate SQL when no extra balance is available' do
    put_account_on_plan(account, captain_copilot_responses: 1, copilot_used: 1)
    expect(account.reload.copilot_responses_available?).to be(false)
    service.create(query)
    turn.release!(:awaiting_background_run)
    analytics.approve
    Captain::Copilot::AnalyticsJob.perform_now(analytics.id)
    expect(statements.grep(/SUM\(.*custom_attributes/i)).to be_empty
    expect(analytics.reload).to be_incomplete
    expect(analytics.error).to be_present
    expect(account.current_usage_period.copilot_responses_consumed).to eq(1)
  end

  it 'expires an unanswered card without executing or charging' do
    service.create(query)
    analytics.update!(created_at: 6.minutes.ago)
    expect(analytics.approve).to be(false)
    expect(analytics.reload).to be_expired
    expect(account.current_usage_period.copilot_responses_consumed).to eq(1)
    expect(Captain::Copilot::AnalyticsJob).not_to have_been_enqueued
  end

  it 'rejects without charging and will not execute a rejected card' do
    service.create(query)
    analytics.reject('Declined')
    Captain::Copilot::AnalyticsJob.perform_now(analytics.id)
    expect(analytics.reload).to be_rejected
    expect(account.current_usage_period.copilot_responses_consumed).to eq(1)
  end

  it 'revalidates eligibility and rolls back the extra receipt on failure' do
    service.create(query)
    turn.release!(:awaiting_background_run)
    analytics.approve
    definition.update!(ai_eligible: false)
    Captain::Copilot::AnalyticsJob.perform_now(analytics.id)
    expect(analytics.reload).to be_incomplete
    expect(analytics.context).not_to have_key('result')
    expect(account.current_usage_period.copilot_responses_consumed).to eq(1)
    expect(AiUsageReservation.count).to eq(1)
  end

  it 'revalidates account membership after approval' do
    service.create(query)
    turn.release!(:awaiting_background_run)
    analytics.approve
    AccountUser.find_by!(account: account, user: user).destroy!
    Captain::Copilot::AnalyticsJob.perform_now(analytics.id)
    expect(analytics.reload).to be_incomplete
    expect(account.current_usage_period.copilot_responses_consumed).to eq(1)
  end

  it 'rolls back quota and result on interrupted execution, then safely retries' do
    service.create(query)
    analytics.update!(status: :running)
    usage = Captain::Copilot::RunUsage.new(analytics)
    expect do
      turn.with_lock do
        analytics.with_lock do
          usage.with_analytics_charge! do
            analytics.update!(context: analytics.context.merge('result' => { 'value' => '2' }))
            raise 'worker interrupted'
          end
        end
      end
    end.to raise_error(RuntimeError, 'worker interrupted')
    expect(analytics.reload.context).not_to have_key('result')
    expect(account.current_usage_period.copilot_responses_consumed).to eq(1)
    turn.with_lock do
      analytics.with_lock do
        usage.with_analytics_charge! { analytics.update!(context: analytics.context.merge('result' => { 'value' => '2' })) }
        usage.with_analytics_charge! { raise 'duplicate execution' }
      end
    end
    expect(account.current_usage_period.copilot_responses_consumed).to eq(2)
  end

  %w[from exclude_from].each do |reference|
    context "with #{reference}" do
      let(:source) do
        CopilotRun::Collection.create!(account: account, user: user, copilot_thread: thread, status: :completed,
                                       context: { resource: 'conversations', selected_ids: [], as_of: Time.current.iso8601,
                                                  selection_truncated: true, filters: { newest: 5000 } })
      end

      it 'rejects non-reconstructible selections before approval, charging or aggregate SQL' do
        query[reference] = source.id
        expect { service.create(query) }.to raise_error(ArgumentError, /complete saved selection/)
        expect(call.reload.background_run).to be_nil
        expect(account.current_usage_period.copilot_responses_consumed).to eq(1)
        expect(statements.grep(/SUM\(.*custom_attributes/i)).to be_empty
      end

      it 'rejects inherited incompleteness even if the source itself can be rebuilt' do
        source.update!(context: source.context.merge('source_incomplete' => true, 'filters' => {}))
        query[reference] = source.id
        expect { service.create(query) }.to raise_error(ArgumentError, /complete saved selection/)
      end

      it 'allows a truncated collection that is reconstructible from its complete filters' do
        source.update!(context: source.context.merge('filters' => {}))
        query[reference] = source.id
        expect { service.create(query) }.to change(CopilotRun::Analytics, :count).by(1)
      end

      it 'rejects a review of a truncated source' do
        review = CopilotRun::Review.create!(account: account, user: user, copilot_thread: thread, source_run: source,
                                            status: :completed, context: { criteria: 'Match', turn_start: 0, turn_limit: 300 })
        query[reference] = review.id
        expect { service.create(query) }.to raise_error(ArgumentError, /complete saved selection/)
      end

      it 'rejects an incomplete review even without truncation' do
        source.update!(context: source.context.merge('selection_truncated' => false))
        review = CopilotRun::Review.create!(account: account, user: user, copilot_thread: thread, source_run: source,
                                            status: :incomplete, context: { criteria: 'Match', turn_start: 0, turn_limit: 300 })
        query[reference] = review.id
        expect { service.create(query) }.to raise_error(ArgumentError, /complete saved selection/)
      end

      it 'propagates a partial review through a collection before rejecting attribute analytics' do
        conversations = Array.new(2) { create(:conversation, account: account) }
        source.update!(context: source.context.merge('filters' => {}, 'selected_ids' => conversations.map(&:id), 'selection_truncated' => false))
        review = CopilotRun::Review.create!(account: account, user: user, copilot_thread: thread, source_run: source,
                                            status: :incomplete, context: { criteria: 'Match', turn_start: 0, turn_limit: 2 })
        review.findings.create!(conversation_id: conversations.first.id, status: :reviewed, matched: true)
        collection_call = turn.tool_calls.create!(call_id: "collection-#{reference}", name: 'get_data')
        collection = Captain::Copilot::CollectionService.new(turn, tool_call: collection_call, token: token).create(
          resource: 'conversations', filters: {}, **{ reference.to_sym => review.id }
        )

        expect(collection[:source_incomplete]).to be(true)
        query[reference] = collection[:collection_id]
        expect { service.create(query) }.to raise_error(ArgumentError, /complete saved selection/)
      end

      it 'accepts a completed review with no conversations left to review' do
        conversation = create(:conversation, account: account)
        source.update!(context: source.context.merge('filters' => {}, 'selected_ids' => [conversation.id], 'selection_truncated' => false))
        review = CopilotRun::Review.create!(account: account, user: user, copilot_thread: thread, source_run: source,
                                            status: :completed, context: { criteria: 'Match', turn_start: 0, turn_limit: 1 })
        review.findings.create!(conversation_id: conversation.id, status: :reviewed, matched: true)
        query[reference] = review.id

        expect { service.create(query) }.to change(CopilotRun::Analytics, :count).by(1)
      end
    end
  end

  context 'with a heavy link dimension' do
    before do
      dimension.update!(attribute_display_type: :link)
      attributes = { definition.attribute_key => 2, dimension.attribute_key => 'https://[2001:db8::1]/?q=one#part' }
      account.conversations.first.update!(custom_attributes: attributes)
    end

    it 'warns before materializing and charges before validating links, exactly once on replay' do
      service.create(query)
      expect(statements.grep(/CREATE TEMPORARY TABLE/)).to be_empty
      turn.release!(:awaiting_background_run)
      analytics.approve
      allow(CustomAttributes::ValueContract).to receive(:valid?).and_wrap_original do |original, *args|
        expect(account.current_usage_period.copilot_responses_consumed).to eq(2)
        original.call(*args)
      end
      2.times { Captain::Copilot::AnalyticsJob.perform_now(analytics.id) }
      expect(analytics.reload).to be_completed
      expect(analytics.context.dig('result', 'aggregate', 'valid_rows')).to eq(1)
      expect(account.current_usage_period.copilot_responses_consumed).to eq(2)
      expect(statements.grep(/CREATE TEMPORARY TABLE/).size).to eq(1)
    end

    it 'never materializes links when the confirmed charge cannot be reserved' do
      put_account_on_plan(account, captain_copilot_responses: 1, copilot_used: 1)
      expect(account.reload.copilot_responses_available?).to be(false)
      service.create(query)
      turn.release!(:awaiting_background_run)
      analytics.approve
      Captain::Copilot::AnalyticsJob.perform_now(analytics.id)
      expect(analytics.reload).to be_incomplete
      expect(statements.grep(/CREATE TEMPORARY TABLE/)).to be_empty
      expect(account.current_usage_period.copilot_responses_consumed).to eq(1)
    end

    it 'rolls back the extra charge, result and table when link validation exceeds the deadline' do
      service.create(query)
      turn.release!(:awaiting_background_run)
      analytics.approve
      start = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      allow(Process).to receive(:clock_gettime).and_call_original
      allow(Process).to receive(:clock_gettime).with(Process::CLOCK_MONOTONIC).and_return(start)
      allow(CustomAttributes::ValueContract).to receive(:valid?).and_wrap_original do |original, *args|
        value = original.call(*args)
        allow(Process).to receive(:clock_gettime).with(Process::CLOCK_MONOTONIC).and_return(start + 6)
        value
      end
      Captain::Copilot::AnalyticsJob.perform_now(analytics.id)
      expect(analytics.reload).to be_incomplete
      expect(analytics.error).to match(/five second deadline/)
      expect(analytics.context).not_to have_key('result')
      expect(account.current_usage_period.copilot_responses_consumed).to eq(1)
      expect(AiUsageReservation.count).to eq(1)
      tables = Conversation.connection.select_values(
        "SELECT relname FROM pg_class WHERE relnamespace = pg_my_temp_schema() AND relname LIKE 'copilot_links_%'"
      )
      expect(tables).to be_empty
    end
  end

  it 'requires the agent to choose a date column rather than silently applying a default' do
    query['filters'] = { 'since' => '2026-01-01' }
    expect { service.create(query) }.to raise_error(ArgumentError, /explicit date_field/)
  end
end
