require 'rails_helper'

RSpec.describe PayphonePaymentMethod do
  include_context 'with Payphone encryption'

  let(:account) { create(:account) }
  let(:actor) { create(:user, account: account, role: :administrator) }
  let(:plan) { Plan.create!(name: 'Starter', slug: SecureRandom.hex(6)) }
  let(:payment) do
    PayphonePayment.create!(account: account, user: actor, plan: plan, client_transaction_id: SecureRandom.uuid,
                            amount: 100, amount_without_tax: 100, amount_with_tax: 0, tax: 0,
                            base_cents: 100, tax_cents: 0, commission_cents: 0)
  end
  let(:consent) do
    PayphoneConsent.create!(account: account, actor: actor, source_payment: payment, purpose: 'save_card',
                            text_version: 'test-v1', text_digest: Digest::SHA256.hexdigest('test consent'), accepted_at: Time.current)
  end
  let(:credentials) do
    { card_token: 'test-card-credential', holder_name: 'Test Holder', holder_document: 'test-document',
      holder_email: 'holder@example.test', holder_phone: '593999999999' }
  end
  let(:method) do
    described_class.create!(account: account, storage_consent: consent, environment: 'test', store_id: 'test-store', **credentials)
  end
  let(:recurring_consent) do
    PayphoneConsent.create!(account: account, actor: actor, source_payment: payment, purpose: 'recurring',
                            text_version: 'test-v2', text_digest: Digest::SHA256.hexdigest('test recurrence'), accepted_at: Time.current)
  end
  let(:mandate) do
    PayphoneBillingMandate.create!(account: account, payphone_payment_method: method, consent: recurring_consent, plan: plan, amount_cents: 100)
  end

  it 'encrypts every credential non-deterministically and reads it after reload' do
    first = method.reload.attributes_before_type_cast.slice(*credentials.keys.map(&:to_s))
    credentials.each do |attribute, value|
      expect(first.fetch(attribute.to_s)).not_to include(value)
      expect(method.public_send(attribute)).to eq(value)
    end
    method.update!(**credentials.transform_values { |value| "#{value}-changed" })
    method.update!(**credentials)
    second = method.reload.attributes_before_type_cast.slice(*credentials.keys.map(&:to_s))
    expect(second.values & first.values).to be_empty
    expect(method.card_token).to eq(credentials[:card_token])
  end

  it 'restores ciphertext into a fresh record and preserves reading through key rotation' do
    ciphertext = method.reload.attributes_before_type_cast.slice(*credentials.keys.map(&:to_s))
    restored = described_class.instantiate(method.attributes.except(*credentials.keys.map(&:to_s)).merge(ciphertext))
    keys = %w[payphone-test-primary rotated-test-key].map { |value| ActiveRecord::Encryption::Key.new(Digest::SHA256.digest(value)) }
    provider = ActiveRecord::Encryption::KeyProvider.new(keys)
    ActiveRecord::Encryption.with_encryption_context(key_provider: provider) do
      expect(restored.card_token).to eq(credentials[:card_token])
      restored.update!(holder_name: 'Rotated Holder')
      expect(restored.reload.holder_name).to eq('Rotated Holder')
    end
    wrong_provider = ActiveRecord::Encryption::KeyProvider.new([keys.last])
    ActiveRecord::Encryption.with_encryption_context(key_provider: wrong_provider) do
      expect(method.reload.holder_name).to eq('Rotated Holder')
      expect { method.reload.card_token }.to raise_error(ActiveRecord::Encryption::Errors::Decryption)
    end
  end

  it 'reads a ciphertext row restored into the database after deleting the original' do
    snapshot = method.reload.attributes_before_type_cast
    connection = described_class.connection
    columns = snapshot.keys.map { |key| connection.quote_column_name(key) }.join(', ')
    values = snapshot.values.map { |value| connection.quote(value) }.join(', ')
    method.destroy!
    connection.execute("INSERT INTO payphone_payment_methods (#{columns}) VALUES (#{values})")
    restored = described_class.find(snapshot.fetch('id'))
    credentials.each { |key, value| expect(restored.public_send(key)).to eq(value) }
  end

  it 'does not expose credentials in SQL logs' do
    output = StringIO.new
    allow(ActiveRecord::Base).to receive(:logger).and_return(ActiveSupport::Logger.new(output))
    method.reload
    credentials.each_value { |value| expect(output.string).not_to include(value) }
  end

  %w[ACTIVE_RECORD_ENCRYPTION_PRIMARY_KEY ACTIVE_RECORD_ENCRYPTION_DETERMINISTIC_KEY ACTIVE_RECORD_ENCRYPTION_KEY_DERIVATION_SALT].each do |key|
    it "refuses credential reads and writes without #{key}" do
      method
      with_modified_env key => nil do
        expect { method.reload.card_token }.to raise_error(Payphone::ConfigurationError)
        expect { method.update!(card_token: 'new-test-token') }.to raise_error(Payphone::ConfigurationError)
      end
    end
  end

  it 'rejects plaintext even when the installation allows legacy unencrypted data' do
    allow(ActiveRecord::Encryption.config).to receive(:support_unencrypted_data).and_return(true)
    method
    sql = described_class.sanitize_sql_array(['UPDATE payphone_payment_methods SET card_token = ? WHERE id = ?', 'legacy-test-token', method.id])
    ActiveRecord::Base.connection.execute(sql)
    expect { method.reload.card_token }.to raise_error(ActiveRecord::Encryption::Errors::Decryption)
  end

  it 'does not serialize credentials even with explicit methods, only or association includes' do
    expect(method.serializable_hash(only: [:card_token], methods: [:card_token], include: :storage_consent).keys)
      .to contain_exactly('id', 'account_id', 'created_at', 'updated_at')
    credentials.each_value { |value| expect(method.inspect).not_to include(value) }
    expect(consent.to_json).not_to include('test-v1')
    expect(mandate.to_json).not_to include('amount_cents', 'consent')
  end

  it 'requires distinct consents for saving and recurrence' do
    expect(method.payphone_billing_mandates).to be_empty
    invalid = PayphoneBillingMandate.new(account: account, payphone_payment_method: method, consent: consent, plan: plan, amount_cents: 100)
    expect(invalid).not_to be_valid
    expect(mandate).to be_valid
  end

  it 'rejects a consent from another account' do
    other_account = create(:account)
    invalid = described_class.new(account: other_account, storage_consent: consent, environment: 'test', store_id: 'test-store', **credentials)
    expect(invalid).not_to be_valid
    expect(invalid.errors[:storage_consent]).to be_present
    expect(PayphoneConsent.new(account: other_account, actor: actor, source_payment: payment, purpose: 'save_card',
                               text_version: 'v1', text_digest: 'a' * 64, accepted_at: Time.current)).not_to be_valid
    expect(PayphoneBillingMandate.new(account: other_account, payphone_payment_method: method, consent: recurring_consent,
                                      plan: plan, amount_cents: 100)).not_to be_valid
  end

  it 'enforces one active card per account in the database even if validation is bypassed' do
    method
    duplicate_consent = consent.dup
    duplicate_consent.save!
    duplicate = method.dup
    duplicate.storage_consent = duplicate_consent
    expect { duplicate.save!(validate: false) }.to raise_error(ActiveRecord::RecordNotUnique)
  end

  it 'deletes all credentials, stops recurrence and retains minimal evidence on withdrawal with the switch off' do
    mandate
    with_modified_env PAYPHONE_TOKENIZATION_ENABLED: nil do
      access = Payphone::TokenizationAccess.new(account: account, actor: actor)
      access.revoke!(id: method.id)
      expect(access.revoke!(id: method.id).status).to eq('revoked')
    end
    expect(method.reload.attributes_before_type_cast.values_at(*credentials.keys.map(&:to_s))).to all(be_nil)
    expect(mandate.reload.status).to eq('revoked')
    expect(consent.reload.revoked_at).to be_present
    expect(recurring_consent.reload.revoked_at).to be_present
    expect(method.update(status: 'active', **credentials)).to be(false)
    expect(mandate.update(status: 'active')).to be(false)
  end

  it 'can withdraw credentials without decryption keys' do
    mandate
    with_modified_env ACTIVE_RECORD_ENCRYPTION_PRIMARY_KEY: nil do
      Payphone::TokenizationAccess.new(account: account, actor: actor).revoke!(id: method.id)
    end
    expect(method.reload.card_token).to be_nil
    expect(mandate.reload.status).to eq('revoked')
  end

  it 'rejects an actual foreign method for an administrator of another account' do
    method
    other_account = create(:account)
    other_admin = create(:user, account: other_account, role: :administrator)
    access = Payphone::TokenizationAccess.new(account: other_account, actor: other_admin)
    expect { access.revoke!(id: method.id) }.to raise_error(ActiveRecord::RecordNotFound)
    expect(method.reload.card_token).to eq(credentials[:card_token])
  end

  it 'retains evidence and financial history after withdrawal' do
    Payphone::TokenizationAccess.new(account: account, actor: actor).revoke!(id: method.id)
    expect(consent.reload.text_digest).to eq(Digest::SHA256.hexdigest('test consent'))
    expect(payment.reload.status).to eq('pending')
    expect(payment.card_token).to be_nil
    expect(consent.update(revoked_at: nil)).to be(false)
  end
end
