RSpec.shared_context 'with Payphone encryption' do
  around do |example|
    with_modified_env ACTIVE_RECORD_ENCRYPTION_PRIMARY_KEY: 'payphone-test-primary',
                      ACTIVE_RECORD_ENCRYPTION_DETERMINISTIC_KEY: 'payphone-test-deterministic',
                      ACTIVE_RECORD_ENCRYPTION_KEY_DERIVATION_SALT: 'payphone-test-salt' do
      key = ActiveRecord::Encryption::Key.new(Digest::SHA256.digest('payphone-test-primary'))
      provider = ActiveRecord::Encryption::KeyProvider.new([key])
      ActiveRecord::Encryption.with_encryption_context(key_provider: provider) { example.run }
    end
  end
end
