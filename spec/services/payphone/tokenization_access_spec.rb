require 'rails_helper'

RSpec.describe Payphone::TokenizationAccess do
  include_context 'with Payphone encryption'

  let(:account) { create(:account) }
  let(:actor) { create(:user, account: account, role: :administrator) }
  let(:access) { described_class.new(account: account, actor: actor) }
  let(:values) do
    { 'ENABLE_PAYPHONE' => true, 'PAYPHONE_STORE_ID' => 'test-store', 'PAYPHONE_TOKEN' => 'test-token',
      'PAYPHONE_ENVIRONMENT' => 'test', 'PAYPHONE_TEST_ACCOUNT_IDS' => account.id.to_s,
      'PAYPHONE_RESPONSE_URL' => 'https://inbox.example.test/payphone/response',
      'PAYPHONE_TAX_RATE' => '15', 'PAYPHONE_CARD_COMMISSION_RATE' => '5.75', 'PAYPHONE_GRACE_DAYS' => '3' }
  end

  around do |example|
    with_modified_env PAYPHONE_TOKENIZATION_ENABLED: 'true', FRONTEND_URL: 'https://inbox.example.test' do
      example.run
    end
  end

  before do
    values.each { |key, value| InstallationConfig.find_or_initialize_by(name: key).update!(value: value) }
  end

  it 'returns only methods of the administrator account' do
    expect(access.payment_methods.where_values_hash).to eq('account_id' => account.id)
  end

  it 'is disabled by default' do
    with_modified_env PAYPHONE_TOKENIZATION_ENABLED: nil do
      expect { access.payment_methods }.to raise_error(Payphone::ConfigurationError)
    end
  end

  it 'fails closed without encryption keys' do
    with_modified_env ACTIVE_RECORD_ENCRYPTION_KEY_DERIVATION_SALT: nil do
      expect { access.payment_methods }.to raise_error(Payphone::ConfigurationError)
    end
  end

  it 'fails closed for incomplete Payphone configuration' do
    InstallationConfig.find_by!(name: 'PAYPHONE_STORE_ID').destroy!
    expect { access.payment_methods }.to raise_error(Payphone::ConfigurationError)
  end

  it 'requires manual Payphone to be enabled' do
    InstallationConfig.find_by!(name: 'ENABLE_PAYPHONE').update!(value: false)
    expect { access.payment_methods }.to raise_error(Payphone::ConfigurationError)
  end

  it 'rejects accounts outside the test allowlist' do
    InstallationConfig.find_by!(name: 'PAYPHONE_TEST_ACCOUNT_IDS').update!(value: '')
    expect { access.payment_methods }.to raise_error(Payphone::AccountNotAllowed)
  end

  it 'rejects Shopify accounts' do
    shopify = create(:account, internal_attributes: { 'billing_provider' => 'shopify' })
    admin = create(:user, account: shopify, role: :administrator)
    InstallationConfig.find_by!(name: 'PAYPHONE_TEST_ACCOUNT_IDS').update!(value: shopify.id.to_s)
    expect { described_class.new(account: shopify, actor: admin).payment_methods }.to raise_error(Payphone::ProviderConflict)
  end

  it 'rejects active Stripe accounts' do
    account.update!(custom_attributes: { 'stripe_customer_id' => 'test-customer', 'subscription_status' => 'active' })
    expect { access.payment_methods }.to raise_error(Payphone::StripeSubscriptionActive)
  end

  it 'rejects an agent, a foreign administrator and an actor without membership for access and withdrawal' do
    agent = create(:user, account: account, role: :agent)
    foreign_admin = create(:user, account: create(:account), role: :administrator)
    outsider = create(:user)
    [agent, foreign_admin, outsider, nil].each do |user|
      unauthorized = described_class.new(account: account, actor: user)
      expect { unauthorized.payment_methods }.to raise_error(Pundit::NotAuthorizedError)
      expect { unauthorized.revoke!(id: 1) }.to raise_error(Pundit::NotAuthorizedError)
    end
  end

  it 'rejects withdrawal of a foreign method before reading its credentials' do
    other_account = create(:account)
    expect { described_class.new(account: other_account, actor: actor).revoke!(id: 1) }.to raise_error(Pundit::NotAuthorizedError)
    expect { access.revoke!(id: 1) }.to raise_error(ActiveRecord::RecordNotFound)
  end
end
