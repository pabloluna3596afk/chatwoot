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
end
