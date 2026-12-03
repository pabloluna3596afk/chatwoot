require 'rails_helper'

RSpec.describe 'Super Admin Installation Config API', type: :request do
  let(:super_admin) { create(:super_admin) }

  describe 'GET /super_admin/installation_configs/new' do
    context 'when it is an unauthenticated super admin' do
      it 'returns unauthorized' do
        get '/super_admin/installation_configs/new'
        expect(response).to have_http_status(:redirect)
      end
    end

    context 'when it is an authenticated super admin' do
      let(:config) { create(:installation_config, { name: 'TESTCONFIG', value: 'TESTVALUE', locked: false }) }

      before do
        config
      end

      it 'shows the installation_configs create page' do
        sign_in(super_admin, scope: :super_admin)
        get '/super_admin/installation_configs/new'
        expect(response).to have_http_status(:success)
      end

      it 'shows the installation_configs edit page' do
        sign_in(super_admin, scope: :super_admin)
        editable_config = InstallationConfig.editable.first
        get "/super_admin/installation_configs/#{editable_config.id}/edit"
        expect(response).to have_http_status(:success)
      end

      it 'shows the installation_configs list page' do
        sign_in(super_admin, scope: :super_admin)
        get '/super_admin/installation_configs'
        expect(response).to have_http_status(:success)
        expect(response.body).to include(config.name)
      end

      it 'keeps the Payphone token out of the generic installation config pages' do
        token_value = ['hidden', 'payphone', SecureRandom.hex(4)].join('-')
        secret = create(:installation_config, name: 'PAYPHONE_TOKEN', value: token_value, locked: false)
        create(:installation_config, name: 'PAYPHONE_BOX_TOKEN', value: 'box-token', locked: false)
        sign_in(super_admin, scope: :super_admin)

        get '/super_admin/installation_configs'

        expect(response.body).not_to include('PAYPHONE_TOKEN', token_value)
        expect(response.body).not_to include('PAYPHONE_BOX_TOKEN', 'box-token')

        get "/super_admin/installation_configs/#{secret.id}"
        expect(response).to have_http_status(:not_found)
        expect(response.body).not_to include(token_value)

        get "/super_admin/installation_configs/#{secret.id}/edit"
        expect(response).to have_http_status(:not_found)
        expect(response.body).not_to include(token_value)
      end

      it 'shows readable Payphone names in the list and details while preserving the editable key' do
        payphone_config = create(:installation_config, name: 'PAYPHONE_GRACE_DAYS', value: '3', locked: false)
        sign_in(super_admin, scope: :super_admin)

        get '/super_admin/installation_configs', params: { search: 'PAYPHONE_GRACE_DAYS' }
        expect(response).to have_http_status(:success)
        expect(response.body).to include('Grace period (days)')

        get "/super_admin/installation_configs/#{payphone_config.id}"
        expect(response).to have_http_status(:success)
        expect(response.body).to include('Grace period (days)')

        get "/super_admin/installation_configs/#{payphone_config.id}/edit"
        expect(response).to have_http_status(:success)
        expect(response.body).to include('value="PAYPHONE_GRACE_DAYS"')
      end
    end
  end

  describe 'PATCH /super_admin/installation_configs/:id' do
    context 'when it is an authenticated super admin' do
      it 'shows a regular success notice for config that does not require restart' do
        sign_in(super_admin, scope: :super_admin)
        config = create(:installation_config, name: 'TESTCONFIG', value: 'TESTVALUE', locked: false)

        patch "/super_admin/installation_configs/#{config.id}", params: {
          installation_config: { name: config.name, value: 'UPDATEDVALUE' }
        }

        expect(response).to have_http_status(:found)
        expect(flash[:notice]).to be_present
        expect(flash[:success]).to be_blank
      end

      it 'shows a restart success notice for runtime config changes' do
        sign_in(super_admin, scope: :super_admin)
        config = create(:installation_config, name: 'OTEL_PROVIDER', value: 'langfuse', locked: false)

        patch "/super_admin/installation_configs/#{config.id}", params: {
          installation_config: { name: config.name, value: 'langfuse' }
        }

        expect(response).to have_http_status(:found)
        expect(flash[:success]).to be_present
        expect(flash[:notice]).to be_blank
      end
    end
  end
end
