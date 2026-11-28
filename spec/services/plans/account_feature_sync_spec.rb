require 'rails_helper'

RSpec.describe Plans::AccountFeatureSync do
  let(:plan) { Plan.create!(name: 'Feature plan', slug: 'feature-plan', feature_keys: %w[captain_integration automations]) }
  let(:account) { create(:account, plan: plan) }

  it 'treats WhatsApp quick setup as a base flag across plan changes' do
    flag = 'whatsapp_embedded_signup_inbox_creation'
    expect(described_class::BASE_FLAGS).to include(flag)
    expect(described_class::SYSTEM_FLAGS).not_to include(flag)
    expect(Plan::PLAN_FLAGS).not_to include(flag)
    account.disable_features!(flag)

    expect(described_class.preview(account)).to include(flag => [false, true])
    described_class.call(account)
    expect(account.reload).to be_feature_enabled(flag)

    plan.update!(feature_keys: ['captain_integration'])
    described_class.call(account)
    expect(account.reload).to be_feature_enabled(flag)
  end

  it 'gives the Copilot ask bar to plans with AI tools for agents and honors exceptions' do
    expect(Plan::PLAN_FLAGS).to include('copilot_ask_bar')
    expect(described_class::BASE_FLAGS).not_to include('copilot_ask_bar')

    plan.update!(feature_keys: %w[captain_integration captain_tasks])
    described_class.call(account)
    expect(account.reload).to be_feature_enabled('copilot_ask_bar')

    plan.update!(feature_keys: %w[captain_integration])
    described_class.call(account)
    expect(account.reload).not_to be_feature_enabled('copilot_ask_bar')

    AccountFeatureOverride.create!(account: account, created_by: create(:user), feature_key: 'captain_tasks', enabled: true,
                                   reason: 'test override')
    described_class.call(account)
    expect(account.reload).to be_feature_enabled('copilot_ask_bar')
  end

  it 'keeps last message sorting enabled as a base flag' do
    expect(described_class::BASE_FLAGS).to include('last_message_sort')
    account.disable_features!(:last_message_sort)
    described_class.call(account)
    expect(account.reload).to be_feature_last_message_sort
  end

  it 'syncs the assigned plan after account creation and plan changes' do
    expect(account).to be_feature_automations

    new_plan = Plan.create!(name: 'Basic plan', slug: 'basic-plan', feature_keys: ['captain_integration'])
    account.update!(plan: new_plan)

    expect(account.reload).not_to be_feature_automations
    expect(account).to be_feature_captain_integration
  end

  it 'applies plan features and turns off omitted plan flags on downgrade' do
    described_class.call(account)
    account.update!(plan: plan)
    expect(account.reload).to be_feature_automations
    expect(account).to be_feature_delayed_automations

    plan.update!(feature_keys: ['captain_integration'])
    described_class.call(account)
    expect(account.reload).not_to be_feature_automations
    expect(account).not_to be_feature_delayed_automations
  end

  it 'applies current on and off exceptions and leaves expired exceptions out' do
    user = create(:user)
    AccountFeatureOverride.create!(account: account, created_by: user, feature_key: 'automations', enabled: false,
                                   reason: 'test override')
    AccountFeatureOverride.create!(account: account, created_by: user, feature_key: 'campaigns', enabled: true,
                                   reason: 'expired', expires_at: 1.day.ago)

    described_class.call(account)
    expect(account.reload).not_to be_feature_automations
    expect(account).not_to be_feature_campaigns
  end

  it 'reports base and plan feature sources and allows an override to remove a base feature' do
    described_class.call(account)
    expect(account.feature_source('inbound_emails')).to eq(:base)
    expect(account.feature_source('automations')).to eq(:plan)

    AccountFeatureOverride.create!(account: account, created_by: create(:user), feature_key: 'inbound_emails',
                                   enabled: false, reason: 'Disabled by owner')
    account.reset_feature_override_cache!
    described_class.call(account)
    expect(account.feature_source('inbound_emails')).to eq(:override_off)
    expect(account.reload).not_to be_feature_inbound_emails
  end

  it 'preserves system and unclassified flags and is idempotent' do
    account.update!(feature_chatwoot_v4: false, feature_internal_tasks: true, feature_custom_roles: true)
    first = described_class.call(account)
    second = described_class.call(account)

    expect(account.reload).not_to be_feature_chatwoot_v4
    expect(account).to be_feature_internal_tasks
    expect(account).not_to be_feature_custom_roles
    expect(first).to be_present
    expect(second).to be_empty
  end

  it 'does nothing for accounts without a plan' do
    account.update!(plan: nil, feature_automations: true)
    expect(described_class.call(account)).to be_nil
    expect(account.reload).to be_feature_automations
  end

  it 'does not alter any flags for a plan without features and exposes a read-only preview' do
    plan.update!(feature_keys: [])
    account.update!(feature_captain_tasks: true)
    expect(Rails.logger).to receive(:warn).with(/plan has no features/)

    expect(described_class.preview(account)).to eq({})
    expect(described_class.call(account)).to be_nil
    expect(account.reload).to be_feature_captain_tasks
  end

  it 'previews the same account feature changes that call applies' do
    account.update!(feature_automations: false, feature_delayed_automations: false)
    changes = described_class.preview(account)

    expect(changes).to include('automations' => [false, true], 'delayed_automations' => [false, true])
    expect(described_class.call(account)).to eq(changes)
    expect(account.reload).to be_feature_automations
  end

  it 'enables paid customer exports and honors an account exception' do
    plan.update!(price_monthly: 19, feature_keys: %w[captain_integration customer_data_export])
    described_class.call(account)
    expect(account.reload).to be_feature_customer_data_export
    expect(account).not_to be_feature_report_export

    AccountFeatureOverride.create!(account: account, created_by: create(:user), feature_key: 'customer_data_export',
                                   enabled: false, reason: 'Owner restriction')
    described_class.call(account)
    expect(account.reload).not_to be_feature_customer_data_export
  end

  it 'disables customer exports on a free plan without that feature' do
    account.enable_features!('customer_data_export')
    described_class.call(account)
    expect(account.reload).not_to be_feature_customer_data_export
  end
end
