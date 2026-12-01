class PayphonePaymentMethod < Payphone::SecureRecord
  CREDENTIAL_ATTRIBUTES = %i[card_token holder_name holder_document holder_email holder_phone].freeze

  belongs_to :account
  belongs_to :storage_consent, class_name: 'PayphoneConsent'
  has_many :payphone_billing_mandates, dependent: :restrict_with_exception

  encrypts(*CREDENTIAL_ATTRIBUTES, deterministic: false, support_unencrypted_data: false, key_provider: Payphone::EncryptionKeyProvider.new)

  attr_readonly :account_id, :storage_consent_id, :environment, :store_id

  validates :status, inclusion: { in: %w[active revoked] }
  validates :environment, inclusion: { in: %w[test production] }
  validates :store_id, presence: true
  validates(*CREDENTIAL_ATTRIBUTES, presence: true, if: :active?)
  validates :account_id, uniqueness: { conditions: -> { where(status: 'active') } }, if: :active?
  validate :valid_storage_consent
  validate :revocation_clears_credentials
  validate :revocation_is_final

  def active?
    status == 'active'
  end

  private

  def valid_storage_consent
    return unless storage_consent
    return if storage_consent.account_id == account_id && storage_consent.purpose == 'save_card' &&
              (!active? || storage_consent.revoked_at.nil?)

    errors.add(:storage_consent, 'must authorize saving a card for this account')
  end

  def revocation_clears_credentials
    return unless status == 'revoked' && (revoked_at.nil? || CREDENTIAL_ATTRIBUTES.any? { |attribute| self[attribute].present? })

    errors.add(:status, 'revocation requires removing credentials and recording its date')
  end

  def revocation_is_final
    errors.add(:status, 'cannot reactivate a revoked method') if persisted? && status_in_database == 'revoked' && active?
  end
end
