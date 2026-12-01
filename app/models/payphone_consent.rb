class PayphoneConsent < Payphone::SecureRecord
  belongs_to :account
  belongs_to :actor, class_name: 'User'
  belongs_to :source_payment, class_name: 'PayphonePayment'

  attr_readonly :account_id, :actor_id, :source_payment_id, :purpose, :text_version, :text_digest, :accepted_at

  validates :purpose, inclusion: { in: %w[save_card recurring] }
  validates :text_version, :accepted_at, presence: true
  validates :text_digest, format: { with: /\A[0-9a-f]{64}\z/ }
  validate :account_matches_payment
  validate :revocation_is_final

  private

  def account_matches_payment
    errors.add(:source_payment, 'must belong to the same account') if source_payment && source_payment.account_id != account_id
  end

  def revocation_is_final
    return unless persisted? && revoked_at_in_database && will_save_change_to_revoked_at?

    errors.add(:revoked_at, 'cannot change withdrawn consent')
  end
end
