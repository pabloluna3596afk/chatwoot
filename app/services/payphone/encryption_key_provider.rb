class Payphone::EncryptionKeyProvider
  def encryption_key
    ensure_configured!
    ActiveRecord::Encryption.key_provider.encryption_key
  end

  def decryption_keys(message)
    ensure_configured!
    ActiveRecord::Encryption.key_provider.decryption_keys(message)
  end

  private

  def ensure_configured!
    return if Chatwoot.encryption_configured?

    raise Payphone::ConfigurationError, 'Payphone tokenization requires all three Active Record encryption keys'
  end
end
