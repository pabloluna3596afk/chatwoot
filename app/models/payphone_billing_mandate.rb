class PayphoneBillingMandate < Payphone::SecureRecord
  belongs_to :account
  belongs_to :payphone_payment_method
  belongs_to :consent, class_name: 'PayphoneConsent'
  belongs_to :plan

  attr_readonly :account_id, :payphone_payment_method_id, :consent_id, :plan_id, :amount_cents, :currency, :interval_days

  validates :status, inclusion: { in: %w[active revoked] }
  validates :currency, inclusion: { in: %w[USD] }
  validates :interval_days, inclusion: { in: [30] }
  validates :amount_cents, numericality: { only_integer: true, greater_than: 0 }
  validates :payphone_payment_method_id, uniqueness: { conditions: -> { where(status: 'active') } }, if: -> { status == 'active' }
  validate :valid_authorization
  validate :revocation_is_final
  validate :active_authorization

  private

  def valid_authorization
    return unless consent && payphone_payment_method
    return if consent.account_id == account_id && payphone_payment_method.account_id == account_id &&
              consent.purpose == 'recurring' && consent.source_payment_id == payphone_payment_method.storage_consent.source_payment_id

    errors.add(:consent, 'must separately authorize recurrence for this account and payment method')
  end

  def active_authorization
    return unless status == 'active' && consent && payphone_payment_method
    return if consent.revoked_at.nil? && payphone_payment_method.active?

    errors.add(:consent, 'must be current and use an active payment method')
  end

  def revocation_is_final
    errors.add(:revoked_at, :blank) if status == 'revoked' && revoked_at.nil?
    errors.add(:status, 'cannot reactivate a revoked mandate') if persisted? && status_in_database == 'revoked' && status == 'active'
  end
end
