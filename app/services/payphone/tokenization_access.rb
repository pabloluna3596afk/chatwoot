class Payphone::TokenizationAccess
  def initialize(account:, actor:)
    @account = account
    @actor = actor
  end

  def payment_methods
    authorize_admin!
    raise Payphone::ConfigurationError unless ENV['PAYPHONE_TOKENIZATION_ENABLED'] == 'true'
    raise Payphone::ConfigurationError unless Chatwoot.encryption_configured?

    values = Payphone::ConfigurationCheck::KEYS.index_with { |key| InstallationConfig.find_by(name: key)&.value }
    enabled = ActiveModel::Type::Boolean.new.cast(values['ENABLE_PAYPHONE'])
    raise Payphone::ConfigurationError unless enabled && Payphone::ConfigurationCheck.call(values: values).valid?
    raise Payphone::AccountNotAllowed unless Payphone::AccountAccess.allowed?(@account)

    Payphone::ProviderEligibility.validate!(@account)
    PayphonePaymentMethod.where(account_id: @account.id)
  end

  # Withdrawal remains possible with the emergency switch off. This is a local
  # credential deletion, not a provider-side revocation or a financial refund.
  def revoke!(id:)
    authorize_admin!
    @account.with_lock do
      method = PayphonePaymentMethod.where(account_id: @account.id).find(id)
      return method if method.status == 'revoked'

      now = Time.current
      method.payphone_billing_mandates.where(status: 'active').find_each do |mandate|
        mandate.update!(status: 'revoked', revoked_at: now)
        mandate.consent.update!(revoked_at: now)
      end
      method.storage_consent.update!(revoked_at: now)
      # Delete without deserializing the old ciphertext: withdrawal must also
      # work after a key loss. The account lock covers methods and mandates.
      PayphonePaymentMethod.where(id: method.id).update_all( # rubocop:disable Rails/SkipsModelValidations
        **PayphonePaymentMethod::CREDENTIAL_ATTRIBUTES.index_with { nil }, status: 'revoked', revoked_at: now, updated_at: now
      )
      method.reload
    end
  end

  private

  def authorize_admin!
    return if @actor && @account.account_users.exists?(user_id: @actor.id, role: :administrator)

    raise Pundit::NotAuthorizedError
  end
end
