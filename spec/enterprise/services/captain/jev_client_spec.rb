require 'rails_helper'

RSpec.describe Captain::JevClient do
  let(:account) { create(:account) }
  let(:thread) { create(:captain_copilot_thread, account: account) }
  let(:turn) { CopilotRun::Turn.create!(account: account, user: thread.user, copilot_thread: thread) }
  let(:usage) { Captain::Copilot::RunUsage.new(turn) }
  let(:client) { described_class.new(account_id: account.id, feature: 'copilot_screening') }

  before do
    account.enable_features!('captain_integration')
    put_account_on_plan(account, captain_copilot_responses: 1)
    allow(described_class).to receive(:api_key).and_return('test-jev-key')
  end

  it 'measures the provider cost in the reserved turn group without charging another unit' do
    usage.reserve!(lease_token: turn.claim)
    request = stub_request(:post, described_class.endpoint).to_return(
      status: 200, body: { model: described_class::DEFAULT_MODEL, answers: { match: { noul: 0.9 } },
                           usage: { cost: 0.000123, input_tokens: 25, output_tokens: 3 } }.to_json
    )

    usage.with_context(feature: 'copilot_screening') { client.call(body: '{}') }

    expect(request).to have_been_requested.once
    expect(AiUsageEvent.where(account: account).sole).to have_attributes(
      bucket: 'copilot', feature: 'copilot_screening', usage_group_id: turn.context.fetch('usage_group_id'),
      cost_usd: BigDecimal('0.000123'), input_tokens: 25, output_tokens: 3, status: 'ok'
    )
    expect(account.current_usage_period.copilot_responses_consumed).to eq(1)
    expect(AiUsageReservation.where(reservation_id: turn.context.fetch('reservation_id')).count).to eq(1)
  end

  it 'does not call a provider without an active parent receipt' do
    expect { usage.with_context(feature: 'copilot_screening') { client.call(body: '{}') } }
      .to(raise_error { |error| expect(error.class.name).to eq('Captain::Copilot::LimitExceededError') })
    expect(WebMock).not_to have_requested(:post, described_class.endpoint)
  end

  it 'records a failed invocation once and leaves settlement to the parent' do
    usage.reserve!(lease_token: turn.claim)
    stub_request(:post, described_class.endpoint).to_return(status: 429, body: 'rate limit')

    expect { usage.with_context(feature: 'copilot_screening') { client.call(body: '{}') } }
      .to(raise_error { |error| expect(error.class.name).to eq('Captain::JevClient::HTTPError') })

    expect(AiUsageEvent.where(account: account).sole).to have_attributes(status: 'error', feature: 'copilot_screening')
    expect(turn.reload.context['usage_state']).to eq('reserved')
  end
end
