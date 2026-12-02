require 'rails_helper'

RSpec.describe 'Attribute analytics metadata', type: :request do
  let(:account) { create(:account) }
  let(:admin) { create(:user, :administrator, account: account) }
  let(:definition) { create(:custom_attribute_definition, account: account) }
  let(:url) { "/api/v1/accounts/#{account.id}/custom_attribute_definitions/#{definition.id}" }

  it 'accepts explicit opt-in and serializes the metadata without changing existing attributes' do
    patch url, headers: admin.create_new_auth_token,
               params: { custom_attribute_definition: { ai_eligible: true, analytics_unit: 'USD' } }, as: :json
    expect(response).to have_http_status(:ok)
    expect(response.parsed_body).to include('ai_eligible' => true, 'analytics_unit' => 'USD', 'analytics_unit_attribute_id' => nil)
    expect(definition.reload.attribute_display_type).to eq('number')
  end

  it 'rejects coercible booleans and malformed units at the request boundary' do
    [{ ai_eligible: 'true' }, { ai_eligible: 1 }, { ai_eligible: nil }, { analytics_unit: [] },
     { analytics_unit: ' ' }, { analytics_unit_attribute_id: '1' }, { analytics_unit_attribute_id: 0 }].each do |metadata|
      patch url, headers: admin.create_new_auth_token, params: { custom_attribute_definition: metadata }, as: :json
      expect(response).to have_http_status(:unprocessable_entity)
    end
    expect(definition.reload.ai_eligible).to be(false)
  end

  it 'rejects foreign unit definitions and requires administrator authorization' do
    foreign = create(:custom_attribute_definition, ai_eligible: true)
    patch url, headers: admin.create_new_auth_token,
               params: { custom_attribute_definition: { ai_eligible: true, analytics_unit_attribute_id: foreign.id } }, as: :json
    expect(response).to have_http_status(:unprocessable_entity)
    agent = create(:user, account: account, role: :agent)
    patch url, headers: agent.create_new_auth_token, params: { custom_attribute_definition: { ai_eligible: true } }, as: :json
    expect(response).to have_http_status(:unauthorized)
  end

  it 'creates opted-out definitions by default and round-trips explicit unit references through create and index' do
    definition
    unit = create(:custom_attribute_definition, account: account, ai_eligible: true, attribute_display_type: :text)
    collection_url = "/api/v1/accounts/#{account.id}/custom_attribute_definitions"
    payload = { attribute_display_name: 'Amount', attribute_key: 'amount', attribute_display_type: 'currency',
                attribute_model: 'conversation_attribute' }
    post collection_url, headers: admin.create_new_auth_token, params: { custom_attribute_definition: payload }, as: :json
    expect(response).to have_http_status(:ok)
    expect(response.parsed_body).to include('ai_eligible' => false)
    id = response.parsed_body.fetch('id')

    patch "#{collection_url}/#{id}", headers: admin.create_new_auth_token,
                                     params: { custom_attribute_definition: { ai_eligible: true, analytics_unit_attribute_id: unit.id } }, as: :json
    expect(response).to have_http_status(:ok)
    expect(response.parsed_body).to include('ai_eligible' => true, 'analytics_unit' => nil, 'analytics_unit_attribute_id' => unit.id)
    get collection_url, headers: admin.create_new_auth_token
    expect(response.parsed_body.find { |item| item['id'] == id }).to include('analytics_unit_attribute_id' => unit.id)
    expect(definition.reload.ai_eligible).to be(false)
  end

  it 'rejects opting company and multi-list definitions into AI analytics' do
    [[:company_attribute, :number], [:contact_attribute, :multi_list]].each do |model, type|
      unsupported = create(:custom_attribute_definition, account: account, attribute_model: model, attribute_display_type: type)
      unsupported_url = "/api/v1/accounts/#{account.id}/custom_attribute_definitions/#{unsupported.id}"
      patch unsupported_url, headers: admin.create_new_auth_token,
                             params: { custom_attribute_definition: { ai_eligible: true } }, as: :json
      expect(response).to have_http_status(:unprocessable_entity)
      expect(unsupported.reload.ai_eligible).to be(false)
    end
  end
end
