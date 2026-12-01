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

  before do
    put_account_on_plan(account, captain_copilot_responses: 2)
    account.enable_features!('captain_integration')
    Captain::Copilot::RunUsage.new(turn).reserve!(lease_token: token)
    create(:conversation, account: account).update_columns(custom_attributes: { definition.attribute_key => 2, dimension.attribute_key => 'USD' })
  end

  it 'persists the canonical query and warns without executing aggregate SQL or reserving another unit' do
    expect_any_instance_of(Captain::Copilot::Aggregation).not_to receive(:calculate_attributes)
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
    put_account_on_plan(account, captain_copilot_responses: 1)
    service.create(query)
    turn.release!(:awaiting_background_run)
    analytics.approve
    expect_any_instance_of(Captain::Copilot::Aggregation).not_to receive(:calculate_attributes)
    Captain::Copilot::AnalyticsJob.perform_now(analytics.id)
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

  it 'requires the agent to choose a date column rather than silently applying a default' do
    query['filters'] = { 'since' => '2026-01-01' }
    expect { service.create(query) }.to raise_error(ArgumentError, /explicit date_field/)
  end
end
