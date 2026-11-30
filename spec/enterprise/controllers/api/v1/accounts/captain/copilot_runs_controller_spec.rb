require 'rails_helper'

RSpec.describe 'Copilot run decisions', type: :request do
  let(:account) { create(:account) }
  let(:user) { create(:user, :administrator, account: account) }
  let(:thread) { create(:captain_copilot_thread, account: account, user: user) }
  let(:turn) { CopilotRun::Turn.create!(account: account, user: user, copilot_thread: thread, status: :awaiting_background_run) }
  let(:call) { turn.tool_calls.create!(call_id: 'act', name: 'act') }
  let(:card) { thread.copilot_messages.create!(message_type: :assistant_approval, message: { approval: { status: 'awaiting_approval' } }) }
  let(:action) do
    CopilotRun::Action.create!(account: account, user: user, copilot_thread: thread, copilot_tool_call: call, status: :awaiting_approval,
                               context: { action: 'add_labels', arguments: { labels: ['billing'] }, target_ids: [1], approval_message_id: card.id })
  end
  let(:url) { "/api/v1/accounts/#{account.id}/captain/copilot_runs/#{action.id}" }

  before { account.enable_features!('captain_integration') }

  it 'requires the owner and account and rejects unauthenticated decisions' do
    post "#{url}/approve", as: :json
    expect(response).to have_http_status(:unauthorized)
    other = create(:user, :administrator, account: account)
    post "#{url}/approve", headers: other.create_new_auth_token, as: :json
    expect(response).to have_http_status(:not_found)
    another = create(:account)
    create(:account_user, account: another, user: user, role: :administrator)
    post "/api/v1/accounts/#{another.id}/captain/copilot_runs/#{action.id}/approve", headers: user.create_new_auth_token, as: :json
    expect(response).to have_http_status(:not_found)
    expect(action.reload).to be_awaiting_approval
  end

  it 'returns the durable card and 422 for replay without another job' do
    post "#{url}/approve", headers: user.create_new_auth_token, as: :json
    expect(response).to have_http_status(:ok)
    expect(response.parsed_body['message']['approval']['status']).to eq('approved')
    post "#{url}/approve", headers: user.create_new_auth_token, as: :json
    expect(response).to have_http_status(:unprocessable_entity)
    expect(response.parsed_body['message']['message']['approval']['status']).to eq('approved')
    expect(Captain::Copilot::ActionJob).to have_been_enqueued.exactly(:once)
  end

  it 'rejects explicitly and when the feature is disabled' do
    account.disable_features!('captain_integration')
    post "#{url}/approve", headers: user.create_new_auth_token, as: :json
    expect(response).to have_http_status(:unprocessable_entity)
    expect(action.reload).to be_rejected
    expect(Captain::Copilot::ActionJob).not_to have_been_enqueued
  end
end
