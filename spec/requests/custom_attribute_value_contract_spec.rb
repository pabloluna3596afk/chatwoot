require 'rails_helper'

RSpec.describe 'Custom attribute value contract', type: :request do
  let(:account) { create(:account) }
  let(:admin) { create(:user, account: account, role: :administrator) }
  let(:contact) { create(:contact, account: account, email: 'original@example.com') }
  let(:conversation) { create(:conversation, account: account, contact: contact) }

  {
    'text' => ['literal', { nested: 'invalid' }],
    'number' => [0, '12'],
    'currency' => [-12.5, 'USD 12'],
    'percent' => [0.5, '50%'],
    'checkbox' => [false, 'false'],
    'date' => %w[2026-12-01 2026-02-30],
    'datetime' => ['2026-12-01T08:30:00-05:00', '2026-12-01T08:30:00'],
    'list' => %w[VIP unknown],
    'multi_list' => [%w[VIP Regular], 'VIP'],
    'link' => ['https://example.com/path', 'javascript:alert(1)']
  }.each do |type, (valid, invalid)|
    context "with #{type}" do
      before do
        create(:custom_attribute_definition, account: account, attribute_model: 'contact_attribute', attribute_key: 'value',
                                             attribute_display_type: type, attribute_values: %w[VIP Regular])
      end

      it 'accepts a correctly typed value through API JSON' do
        patch "/api/v1/accounts/#{account.id}/contacts/#{contact.id}", params: { custom_attributes: { value: valid } },
                                                                       headers: admin.create_new_auth_token, as: :json
        expect(response).to have_http_status(:success)
        expect(contact.reload.custom_attributes['value']).to eq(valid)
      end

      it 'rejects an invalid value with 422 and the attribute key' do
        patch "/api/v1/accounts/#{account.id}/contacts/#{contact.id}", params: { custom_attributes: { value: invalid } },
                                                                       headers: admin.create_new_auth_token, as: :json
        expect(response).to have_http_status(:unprocessable_entity)
        expect(response.parsed_body['error']).to include('value', type)
        expect(contact.reload.custom_attributes).not_to have_key('value')
      end

      it 'imports a valid CSV cell as the documented type' do
        data_import = create(:data_import, account: account)
        csv = CSV.generate do |rows|
          rows << %w[email value]
          rows << ['valid@example.com', valid.is_a?(Array) ? valid.to_json : valid]
        end
        data_import.import_file.attach(io: StringIO.new(csv), filename: 'values.csv')
        DataImportJob.perform_now(data_import)
        expect(account.contacts.from_email('valid@example.com').custom_attributes['value']).to eq(valid)
        expect(data_import.reload.processed_records).to eq(1)
      end

      it 'validates CSV cells by type without interpreting text as structured JSON' do
        data_import = create(:data_import, account: account)
        # API-only string coercion cases are valid transport strings in CSV.
        bad_cell = %w[number checkbox].include?(type) ? 'garbage' : invalid
        bad_cell = bad_cell.to_json if bad_cell.is_a?(Hash)
        csv = CSV.generate do |rows|
          rows << %w[email name value]
          rows << [contact.email, 'Changed', bad_cell]
        end
        data_import.import_file.attach(io: StringIO.new(csv), filename: 'invalid.csv')
        DataImportJob.perform_now(data_import)
        if type == 'text'
          expect(data_import.reload.processed_records).to eq(1)
          expect(contact.reload.custom_attributes['value']).to eq(bad_cell)
        else
          expect(data_import.reload.processed_records).to eq(0)
          expect(data_import.failed_records.download).to include('value', type)
          expect(contact.reload.name).not_to eq('Changed')
        end
      end

      it 'writes valid automation values using the shared contract' do
        ActionService.new(conversation).update_contact_custom_attribute({ attribute_key: 'value', value: valid })
        expect(contact.reload.custom_attributes['value']).to eq(valid)
      end

      it 'rejects invalid automation values at execution' do
        bad_value = %w[number checkbox].include?(type) ? 'garbage' : invalid
        expect do
          ActionService.new(conversation).update_contact_custom_attribute({ attribute_key: 'value', value: bad_value })
        end.to raise_error(ActionController::ParameterMissing)
        expect(contact.reload.custom_attributes).not_to have_key('value')
      end
    end
  end

  it 'rejects invalid literal actions when saving a rule via API' do
    create(:custom_attribute_definition, account: account, attribute_model: 'contact_attribute', attribute_key: 'amount',
                                         attribute_display_type: 'number')
    post "/api/v1/accounts/#{account.id}/automation_rules", headers: admin.create_new_auth_token, as: :json,
                                                            params: { name: 'Invalid', event_name: 'conversation_updated', conditions: [],
                                                                      actions: [{ action_name: 'update_contact_custom_attribute',
                                                                                  action_params: [{ attribute_key: 'amount', value: 'abc' }] }] }
    expect(response).to have_http_status(:unprocessable_entity)
    expect(response.body).to include('amount', 'number')
    expect(account.automation_rules).to be_empty
  end

  it 'validates conversation values and preserves untouched invalid legacy values on merge' do
    create(:custom_attribute_definition, account: account, attribute_key: 'amount', attribute_display_type: 'number')
    conversation.update!(custom_attributes: { amount: 'legacy' })
    post "/api/v1/accounts/#{account.id}/conversations/#{conversation.display_id}/custom_attributes",
         headers: admin.create_new_auth_token, params: { custom_attributes: { other: 'value' }, merge: true }, as: :json
    expect(response).to have_http_status(:success)
    expect(conversation.reload.custom_attributes).to include('amount' => 'legacy')

    post "/api/v1/accounts/#{account.id}/conversations/#{conversation.display_id}/custom_attributes",
         headers: admin.create_new_auth_token, params: { custom_attributes: { amount: 'bad' }, merge: true }, as: :json
    expect(response).to have_http_status(:unprocessable_entity)
    expect(conversation.reload.custom_attributes['amount']).to eq('legacy')
  end

  it 'merges a conversation patch and tolerates unchanged invalid history in a full payload' do
    create(:custom_attribute_definition, account: account, attribute_key: 'amount', attribute_display_type: 'number')
    create(:custom_attribute_definition, account: account, attribute_key: 'day', attribute_display_type: 'date')
    conversation.update!(custom_attributes: { amount: 'legacy', unrelated: 'keep' })
    headers = admin.create_new_auth_token
    path = "/api/v1/accounts/#{account.id}/conversations/#{conversation.display_id}/custom_attributes"

    post path, headers: headers, params: { custom_attributes: { day: '2026-12-01' }, merge: true }, as: :json
    expect(response).to have_http_status(:success)
    expect(conversation.reload.custom_attributes).to eq('amount' => 'legacy', 'unrelated' => 'keep', 'day' => '2026-12-01')

    post path, headers: headers, params: { custom_attributes: conversation.custom_attributes.merge('day' => '2026-12-02') }, as: :json
    expect(response).to have_http_status(:success)
    expect(conversation.reload.custom_attributes).to include('amount' => 'legacy', 'day' => '2026-12-02')

    post path, headers: headers, params: { custom_attributes: { amount: 'changed-invalid' }, merge: true }, as: :json
    expect(response).to have_http_status(:unprocessable_entity)
    expect(conversation.reload.custom_attributes['amount']).to eq('legacy')
  end

  it 'accepts echoed invalid contact history without allowing new invalid values' do
    create(:custom_attribute_definition, account: account, attribute_model: 'contact_attribute', attribute_key: 'amount',
                                         attribute_display_type: 'number')
    contact.update!(custom_attributes: { amount: 'legacy', unrelated: 'keep' })
    headers = admin.create_new_auth_token
    path = "/api/v1/accounts/#{account.id}/contacts/#{contact.id}"

    patch path, headers: headers, params: { custom_attributes: { amount: 'legacy', other: 'after' } }, as: :json
    expect(response).to have_http_status(:success)
    expect(contact.reload.custom_attributes).to eq('amount' => 'legacy', 'unrelated' => 'keep', 'other' => 'after')

    patch path, headers: headers, params: { custom_attributes: { amount: 'changed-invalid' } }, as: :json
    expect(response).to have_http_status(:unprocessable_entity)
    expect(contact.reload.custom_attributes['amount']).to eq('legacy')
  end

  it 'accepts unchanged invalid company history and rejects a changed invalid value' do
    account.enable_features!(:companies)
    create(:custom_attribute_definition, account: account, attribute_model: 'company_attribute', attribute_key: 'amount',
                                         attribute_display_type: 'number')
    company = create(:company, account: account, custom_attributes: { amount: 'legacy', unrelated: 'keep' })
    headers = admin.create_new_auth_token
    path = "/api/v1/accounts/#{account.id}/companies/#{company.id}"

    patch path, headers: headers, params: { company: { custom_attributes: { amount: 'legacy', other: 'after' } } }, as: :json
    expect(response).to have_http_status(:success)
    expect(company.reload.custom_attributes).to eq('amount' => 'legacy', 'unrelated' => 'keep', 'other' => 'after')

    patch path, headers: headers, params: { company: { custom_attributes: { amount: 'changed-invalid' } } }, as: :json
    expect(response).to have_http_status(:unprocessable_entity)
    expect(company.reload.custom_attributes['amount']).to eq('legacy')
  end
end
