require 'rails_helper'

RSpec.describe 'Super Admin management pages', type: :request do
  let(:super_admin) { create(:super_admin) }

  before { sign_in(super_admin, scope: :super_admin) }

  %w[settings instance_status push_diagnostics extra_packs account_extra_balances account_plan_usages ai_model_prices
     installation_configs platform_apps agent_bots access_tokens ai_usage].each do |page|
    it "renders #{page} within the shared administration shell" do
      get "/super_admin/#{page}"

      expect(response).to have_http_status(:ok), response.body
      expect(response.body).to include('data-command-bar')
      expect(response.body).not_to include('translation_missing')
    end
  end

  it 'keeps AI usage filters and the filtered CSV export' do
    account = create(:account)

    get '/super_admin/ai_usage', params: { account_id: account.id, month: '2026-11' }

    document = Nokogiri::HTML(response.body)
    export = document.css('a').find { |link| link['href']&.include?('/super_admin/ai_usage/export') }
    expect(response).to have_http_status(:ok)
    expect(export['href']).to include("account_id=#{account.id}", 'month=2026-11')
    expect(document.at_css('input[name="month"]')['value']).to eq('2026-11')
    expect(document.at_css('select[name="account_id"] option[selected]')['value']).to eq(account.id.to_s)
  end

  it 'keeps push testing and subscription deletion on the existing diagnostics route' do
    user = create(:user)
    create(:notification_subscription, user: user)

    get '/super_admin/push_diagnostics', params: { user_query: user.id.to_s }

    expect(response).to have_http_status(:ok), response.body
    expect(response.body).to include('subscription_ids[]', 'Send Test Push to Selected', 'Delete Selected Subscriptions')
    expect(response.body).to include(destroy_subscriptions_super_admin_push_diagnostics_path, 'data-confirm')
    expect(response.body).not_to include('translation_missing')
  end
end
