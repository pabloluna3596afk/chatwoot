require 'rails_helper'

RSpec.describe 'Calendar template submission API', type: :request do
  let(:account) { create(:account, locale: 'es') }
  let(:admin) { create(:user, account: account, role: :administrator) }
  let(:channel) do
    create(:channel_whatsapp, account: account, provider: 'whatsapp_cloud', sync_templates: false,
                              validate_provider_config: false,
                              provider_config: { 'business_account_id' => 'waba-1' }, message_templates: [])
  end
  let(:path) { "/api/v1/accounts/#{account.id}/integrations/calendar_connections/template_drafts/submit" }
  let(:params) { { functions: ['confirmation'], waba_ids: ['waba-1'] } }

  before do
    channel
    channel.update!(provider_config: channel.provider_config.merge('business_account_id' => 'waba-1'))
    Calendar::TemplateDrafts::Provisioner.new(account: account).perform
  end

  it 'submits the selected appointment template to Meta through the existing background job' do
    expect { post path, headers: admin.create_new_auth_token, params: params, as: :json }
      .to have_enqueued_job(Whatsapp::SubmitTemplateDraftJob)
    expect(response).to have_http_status(:accepted)
    expect(response.parsed_body['submissions'].sole).to include('status' => 'submitting', 'waba_id' => 'waba-1')
    expect(response.parsed_body).to include('skipped' => [], 'failed' => [])
    expect(Message.count).to eq(0)

    expect { post path, headers: admin.create_new_auth_token, params: params, as: :json }
      .not_to have_enqueued_job(Whatsapp::SubmitTemplateDraftJob)
    expect(response.parsed_body['skipped']).to include(hash_including('reason' => 'already_submitted'))
  end

  it 'rejects an agent and invalid function or destination selections' do
    agent = create(:user, account: account, role: :agent)
    post path, headers: agent.create_new_auth_token, params: params, as: :json
    expect(response).to have_http_status(:unauthorized)

    post path, headers: admin.create_new_auth_token, params: { functions: ['unknown'], waba_ids: ['waba-1'] }, as: :json
    expect(response).to have_http_status(:unprocessable_entity)
    post path, headers: admin.create_new_auth_token, params: { functions: ['confirmation'], waba_ids: ['other'] }, as: :json
    expect(response).to have_http_status(:unprocessable_entity)
    account.update!(calendar_template_preparation: account.calendar_template_preparation.deep_dup.merge('results' => {}))
    post path, headers: admin.create_new_auth_token, params: params, as: :json
    expect(response).to have_http_status(:unprocessable_entity)
  end

  it 'returns per-destination failures without exposing the exception message' do
    allow(Whatsapp::SubmitTemplateDraftService).to receive(:new).and_raise('secret queue details')

    post path, headers: admin.create_new_auth_token, params: params, as: :json

    expect(response).to have_http_status(:accepted)
    expect(response.parsed_body['submissions'].sole.dig('error_details', 'code')).to eq('submission_failed')
    expect(response.parsed_body['failed']).to include(hash_including('reason' => 'submission_failed'))
    expect(response.body).not_to include('secret queue details')
  end

  context 'with account A owning A1/A2 and account B owning B1' do
    let!(:second_destination) do
      create(:channel_whatsapp, account: account, provider: 'whatsapp_cloud', sync_templates: false,
                                validate_provider_config: false, provider_config: { 'business_account_id' => 'A2' }, message_templates: [])
    end
    let!(:foreign_destination) do
      create(:channel_whatsapp, provider: 'whatsapp_cloud', sync_templates: false,
                                validate_provider_config: false, provider_config: { 'business_account_id' => 'B1' }, message_templates: [])
    end

    before do
      second_destination.update!(provider_config: second_destination.provider_config.merge('business_account_id' => 'A2'))
      foreign_destination.update!(provider_config: foreign_destination.provider_config.merge('business_account_id' => 'B1'))
    end

    it 'creates exactly one submission and job only for the selected A1 destination' do
      expect { post path, headers: admin.create_new_auth_token, params: params, as: :json }
        .to change(WhatsappTemplateSubmission, :count).by(1)
        .and have_enqueued_job(Whatsapp::SubmitTemplateDraftJob).exactly(:once)

      expect(response).to have_http_status(:accepted)
      expect(WhatsappTemplateSubmission.where(account: account).pluck(:waba_id)).to eq(['waba-1'])
      expect(foreign_destination.account.whatsapp_template_drafts.count).to eq(0)
      expect(second_destination.reload.message_templates).to eq([])
      expect(foreign_destination.reload.message_templates).to eq([])
    end

    it 'rejects a mixed A1/B1 selection before creating any submission or job' do
      expect do
        post path, headers: admin.create_new_auth_token,
                   params: { functions: %w[confirmation], waba_ids: %w[waba-1 B1] }, as: :json
      end.not_to change(WhatsappTemplateSubmission, :count)
      expect(response).to have_http_status(:unprocessable_entity)
      expect(Whatsapp::SubmitTemplateDraftJob).not_to have_been_enqueued
      expect(account.whatsapp_template_drafts.where.not(waba_id: nil)).to be_empty
      expect(foreign_destination.account.whatsapp_template_drafts.count).to eq(0)
    end

    it 'creates one submission and job when two numbers share A1' do
      sibling = create(:channel_whatsapp, account: account, provider: 'whatsapp_cloud', sync_templates: false,
                                          validate_provider_config: false, provider_config: channel.provider_config)
      sibling.update!(provider_config: channel.provider_config)
      expect { post path, headers: admin.create_new_auth_token, params: params, as: :json }
        .to change(WhatsappTemplateSubmission, :count).by(1)
        .and have_enqueued_job(Whatsapp::SubmitTemplateDraftJob).exactly(:once)
      expect(response).to have_http_status(:accepted)
      expect(response.parsed_body['submissions'].size).to eq(1)
      expect(response.parsed_body['submissions'].sole['waba_id']).to eq('waba-1')
    end
  end
end
