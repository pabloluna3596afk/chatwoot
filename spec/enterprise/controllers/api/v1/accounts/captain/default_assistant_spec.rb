require 'rails_helper'

RSpec.describe 'Default Captain assistant API contract', type: :request do
  let(:account) { create(:account) }
  let(:admin) { create(:user, account: account, role: :administrator) }
  let(:agent) { create(:user, account: account, role: :agent) }
  let(:assistant) { account.captain_assistants.sole }
  let(:endpoint) { "/api/v1/accounts/#{account.id}/captain/copilot_threads" }

  before do
    account.enable_features!('captain_integration')
    put_account_on_plan(account, captain_copilot_responses: 5)
  end

  it 'lists the provisioned assistant for an agent and selects it when no id is supplied' do
    get "/api/v1/accounts/#{account.id}/captain/assistants", headers: agent.create_new_auth_token
    expect(response).to have_http_status(:ok)
    expect(response.parsed_body['payload'].pluck('id')).to eq([assistant.id])
    post endpoint, params: { message: 'Ayuda' }, headers: agent.create_new_auth_token, as: :json
    expect(response).to have_http_status(:success)
    expect(CopilotThread.last.assistant).to eq(assistant)
    expect(account.internal_captain_assistants).to be_empty
  end

  it 'allows normal editing by an administrator and denies editing by an agent' do
    url = "/api/v1/accounts/#{account.id}/captain/assistants/#{assistant.id}"
    patch url, params: { assistant: { name: 'Personalizado' } }, headers: agent.create_new_auth_token, as: :json
    expect(response).to have_http_status(:unauthorized)
    patch url, params: { assistant: { name: 'Personalizado' } }, headers: admin.create_new_auth_token, as: :json
    expect(response).to have_http_status(:ok)
    expect(assistant.reload.name).to eq('Personalizado')
  end

  it 'does not permit clients to alter either internal marker' do
    patch "/api/v1/accounts/#{account.id}", params: {
      default_captain_assistant_eligible: false, default_captain_assistant_completed: false,
      settings: { default_captain_assistant_eligible: false, default_captain_assistant_completed: false }
    }, headers: admin.create_new_auth_token, as: :json
    expect(response).to have_http_status(:ok)
    expect(account.reload.settings).to include(Captain::DefaultAssistantProvisioner::ELIGIBLE_KEY => true,
                                               Captain::DefaultAssistantProvisioner::COMPLETED_KEY => true)
  end

  it 'keeps internal markers out of account responses while preserving ordinary settings' do
    account.update!(reporting_timezone: 'America/Guayaquil')
    get "/api/v1/accounts/#{account.id}", headers: admin.create_new_auth_token, as: :json
    expect(response).to have_http_status(:ok)
    settings = response.parsed_body.fetch('settings')
    expect(settings).to include('reporting_timezone' => 'America/Guayaquil')
    expect(settings).not_to have_key(Captain::DefaultAssistantProvisioner::ELIGIBLE_KEY)
    expect(settings).not_to have_key(Captain::DefaultAssistantProvisioner::COMPLETED_KEY)
    expect(account.reload.settings[Captain::DefaultAssistantProvisioner::COMPLETED_KEY]).to be(true)
  end

  it 'does not allow an old account to opt into automatic provisioning through the settings API' do
    assistant.destroy!
    account.update!(settings: {})
    patch "/api/v1/accounts/#{account.id}", params: {
      default_captain_assistant_eligible: true, settings: { default_captain_assistant_eligible: true }
    }, headers: admin.create_new_auth_token, as: :json
    expect(response).to have_http_status(:ok)
    account.disable_features!('captain_integration')
    account.enable_features!('captain_integration')
    expect(account.reload.settings).not_to have_key(Captain::DefaultAssistantProvisioner::ELIGIBLE_KEY)
    expect(account.captain_assistants).to be_empty
  end

  it 'keeps the lazy fallback usable with zero visible slots without exposing or consuming a visible slot' do
    assistant.destroy!
    put_account_on_plan(account, max_captain_assistants: 0, captain_copilot_responses: 5)
    post endpoint, params: { message: 'Ayuda' }, headers: agent.create_new_auth_token, as: :json
    expect(response).to have_http_status(:success)
    internal = CopilotThread.last.assistant
    expect(internal).to be_internal
    post endpoint, params: { message: 'Otra pregunta' }, headers: agent.create_new_auth_token, as: :json
    expect(CopilotThread.last.assistant).to eq(internal)
    get "/api/v1/accounts/#{account.id}/captain/assistants", headers: agent.create_new_auth_token
    expect(response.parsed_body['payload']).to eq([])
    expect(account.captain_assistants).to be_empty
  end

  it 'keeps explicit selection with several assistants and rejects foreign or deleted ids' do
    original = assistant
    latest = create(:captain_assistant, account: account, created_at: 1.minute.from_now)
    post endpoint, params: { message: 'Ayuda', assistant_id: original.id }, headers: agent.create_new_auth_token, as: :json
    expect(response).to have_http_status(:success)
    first_thread = CopilotThread.last
    expect(first_thread.assistant).to eq(original)
    post endpoint, params: { message: 'Otra pregunta' }, headers: agent.create_new_auth_token, as: :json
    expect(CopilotThread.last.assistant).to eq(latest)
    expect(first_thread.reload.assistant).to eq(original)
    foreign = create(:captain_assistant)
    latest.destroy!
    [foreign.id, latest.id].each do |id|
      expect do
        post endpoint, params: { message: 'Ayuda', assistant_id: id }, headers: agent.create_new_auth_token, as: :json
      end.not_to change(CopilotThread, :count)
      expect(response).to have_http_status(:not_found)
    end
  end

  it 'does not equate a response pause or inbox hours with Copilot eligibility' do
    put_account_on_plan(account, monthly_messages: 0, captain_copilot_responses: 5)
    assistant.update!(config: assistant.config.merge('response_window' => 'business_hours'))
    inbox = create(:inbox, account: account, working_hours_enabled: true)
    association = assistant.captain_inboxes.create!(inbox: inbox)
    association.destroy!
    allow(Llm::Config).to receive(:api_key_configured?).and_return(true)
    expect(assistant.paused_reason).to eq(:quota_exhausted)
    post endpoint, params: { message: 'Ayuda' }, headers: agent.create_new_auth_token, as: :json
    expect(response).to have_http_status(:success)
    expect(CopilotThread.last.assistant).to eq(assistant)
  end

  it 'can select without a provider key but does not promise generation' do
    allow(Llm::Config).to receive(:api_key_configured?).and_return(false)
    expect(assistant.paused_reason).to eq(:missing_key)
    expect(Captain::Copilot::AssistantResolver.new(account: account).perform).to eq(assistant)
    expect(AiUsageEvent.count).to eq(0)
  end

  it 'rejects exhausted Copilot credit without creating a thread or another assistant' do
    put_account_on_plan(account, captain_copilot_responses: 0)
    expect do
      post endpoint, params: { message: 'Ayuda' }, headers: agent.create_new_auth_token, as: :json
    end.not_to change(CopilotThread, :count)
    expect(response).to have_http_status(:too_many_requests)
    expect(account.captain_assistants.count).to eq(1)
    expect(account.internal_captain_assistants).to be_empty
  end

  it 'does not enable the engine just because an assistant or agent tools exist' do
    account.disable_features!('captain_integration')
    account.enable_features!('captain_tasks')
    post endpoint, params: { message: 'Ayuda' }, headers: agent.create_new_auth_token, as: :json
    expect(response).to have_http_status(:forbidden)
    expect(CopilotThread.count).to eq(0)
    expect(account.captain_assistants.count).to eq(1)
  end
end
