require 'rails_helper'

RSpec.describe 'Super Admin resource forms', type: :request do
  let(:super_admin) { create(:super_admin) }

  before { sign_in(super_admin, scope: :super_admin) }

  around do |example|
    # Production falls back to English for untranslated strings and date formats.
    backend = I18n.backend
    faker_locale = Faker::Config.own_locale
    Faker::Config.locale = :en
    fallbacks = I18n.fallbacks
    I18n.backend = backend.dup.extend(I18n::Backend::Fallbacks)
    I18n.fallbacks = I18n::Locale::Fallbacks.new(:en)
    I18n.with_locale(locale) { example.run }
  ensure
    Faker::Config.locale = faker_locale
    I18n.backend = backend
    I18n.fallbacks = fallbacks
  end

  resource_actions = {
    accounts: %i[index new show edit], users: %i[index new show edit], plans: %i[index new show edit],
    installation_configs: %i[index new show edit], ai_model_prices: %i[index new edit],
    extra_packs: %i[index new show edit], platform_apps: %i[index new show edit],
    platform_banners: %i[index new show edit], agent_bots: %i[index new show edit],
    account_users: %i[new], account_extra_balances: %i[index new show],
    account_plan_usages: %i[index show], access_tokens: %i[index show]
  }
  required_ids = %w[user_name user_email]

  %i[en es].each do |language|
    context "with #{language} locale" do
      let(:locale) { language }

      resource_actions.each do |resource, actions|
        context "with #{resource}" do
          before do
            allow(ChatwootApp).to receive(:chatwoot_cloud?).and_return(true) if resource == :platform_banners
          end

          let(:record) do
            case resource
            when :accounts then create(:account)
            when :users then create(:user)
            when :plans then Plan.create!(name: 'Form QA', slug: 'form-qa')
            when :installation_configs then InstallationConfig.create!(name: 'FORM_QA', value: 'QA', locked: false)
            when :ai_model_prices
              AiModelPrice.create!(model: 'form-qa', effective_from: Time.current, input_per_million: 1,
                                   cached_input_per_million: 0, output_per_million: 1)
            when :extra_packs then ExtraPack.create!(bucket: 'copilot', units: 123, price_usd: 1, display_order: 1)
            when :platform_apps then create(:platform_app)
            when :platform_banners then PlatformBanner.create!(banner_message: 'Form QA')
            when :agent_bots then create(:agent_bot)
            when :account_users then create(:account_user)
            when :account_extra_balances
              AccountExtraBalance.create!(account: create(:account), bucket: 'copilot', units_total: 10, units_remaining: 10,
                                          source: 'courtesy', expires_at: 1.day.from_now)
            when :account_plan_usages
              AccountPlanUsage.create!(account: create(:account), period_start: Time.current, period_end: 1.month.from_now)
            when :access_tokens then create(:user).access_token
            end
          end

          actions.each do |action|
            it "renders #{action} with the administration shell" do
              path = "/super_admin/#{resource}"
              path += '/new' if action == :new
              path += "/#{record.id}" if %i[show edit].include?(action)
              path += '/edit' if action == :edit

              get path

              expect(response).to have_http_status(:ok)
              expect(response.body).to include('data-command-bar')
              expect(response.body).not_to include('translation_missing')
              next unless %i[new edit].include?(action)

              document = Nokogiri::HTML(response.body)
              expect(document.at_css('[data-form-actions] input[type=submit]')).to be_present
              expect(document.css('main form .field-unit__label')).to be_empty
              document.css('main form textarea, main form input[type=file], #installation_config_value').each do |control|
                expect(document.at_css("label[for='#{control['id']}']")).to be_present
              end
              document.css('main form [role=tab]').each do |tab|
                expect(document.at_css("##{tab['aria-controls']}")['aria-labelledby']).to eq(tab['id'])
              end
            end
          end
        end
      end

      it 'keeps the required marker inside the name and email labels' do
        get '/super_admin/users/new'

        document = Nokogiri::HTML(response.body)
        required_ids.each do |id|
          expect(document.at_css("label[for=#{id}] span[aria-hidden=true]").text).to eq('*')
        end
      end

      it 'shows server errors beside fields and opens the failing section' do
        plan = Plan.create!(name: 'Form QA', slug: 'form-qa')
        cookies[:super_admin_tab] = "/super_admin/plans/#{plan.id}#form-3"

        patch "/super_admin/plans/#{plan.id}", params: { plan: { name: '', slug: 'edited-slug' } }

        document = Nokogiri::HTML(response.body)
        expect(document.at_css('#error_explanation')).to be_present
        expect(document.at_css('#plan_name').ancestors('[data-field]').first.at_css('[data-field-error]').text).to be_present
        expect(document.at_css('#plan_slug')['value']).to eq('edited-slug')
        expect(document.at_css('[role=tab][aria-selected=true]')['aria-controls']).to eq('panel-form-0')
        expect(document.at_css('#panel-form-0')['hidden']).to be_nil
      end
    end
  end
end
