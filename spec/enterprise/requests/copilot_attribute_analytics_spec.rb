require 'rails_helper'

RSpec.describe 'Copilot attribute analytics authorization', type: :request do
  let(:account) { create(:account) }
  let(:user) { create(:user, :administrator, account: account) }
  let(:thread) { create(:captain_copilot_thread, account: account, user: user) }
  let(:turn) { CopilotRun::Turn.create!(account: account, user: user, copilot_thread: thread, status: :awaiting_background_run) }
  let(:call) { turn.tool_calls.create!(call_id: 'analytics', name: 'get_data') }
  let(:card) { thread.copilot_messages.create!(message_type: :assistant_approval, message: { approval: { status: 'awaiting_approval' } }) }
  let(:analytics) do
    CopilotRun::Analytics.create!(account: account, user: user, copilot_thread: thread, copilot_tool_call: call,
                                  status: :awaiting_approval, context: { query: { resource: 'contacts' }, approval_message_id: card.id })
  end
  let(:url) { "/api/v1/accounts/#{account.id}/captain/copilot_runs/#{analytics.id}/approve" }

  before { account.enable_features!('captain_integration') }

  it 'binds approval to the authenticated actor and account' do
    post url, as: :json
    expect(response).to have_http_status(:unauthorized)
    other = create(:user, :administrator, account: account)
    post url, headers: other.create_new_auth_token, as: :json
    expect(response).to have_http_status(:not_found)
    foreign = create(:account)
    create(:account_user, account: foreign, user: user, role: :administrator)
    post "/api/v1/accounts/#{foreign.id}/captain/copilot_runs/#{analytics.id}/approve", headers: user.create_new_auth_token, as: :json
    expect(response).to have_http_status(:not_found)
    expect(analytics.reload).to be_awaiting_approval
  end

  it 'uses the persisted query and permits a single authenticated approval' do
    post url, headers: user.create_new_auth_token, params: { query: { resource: 'conversations' }, approved: true }, as: :json
    expect(response).to have_http_status(:ok)
    expect(analytics.reload.context['query']).to eq('resource' => 'contacts')
    post url, headers: user.create_new_auth_token, as: :json
    expect(response).to have_http_status(:unprocessable_entity)
    expect(Captain::Copilot::AnalyticsJob).to have_been_enqueued.exactly(:once)
  end
end
