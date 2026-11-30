require 'rails_helper'

RSpec.describe 'Super Admin help center configuration', type: :request do
  let(:super_admin) { create(:super_admin) }

  before do
    sign_in(super_admin, scope: :super_admin)
  end

  it 'saves the help center URL from general settings' do
    post '/super_admin/app_config?config=general',
         params: { app_config: { HELP_CENTER_URL: 'https://help.example.com/guide' } }

    expect(response).to redirect_to(super_admin_settings_path)
    expect(InstallationConfig.find_by!(name: 'HELP_CENTER_URL').value).to eq('https://help.example.com/guide')
  end
end
