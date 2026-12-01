class Payphone::BillingCycle
  def self.current_for(account)
    return unless Payphone::ProviderEligibility.allowed?(account)

    payment = account.payphone_payments.where(status: 'approved').where.not(period_end: nil).order(period_end: :desc, id: :desc).first
    return unless payment

    payment if owned?(account, payment)
  end

  def self.owned?(account, payment)
    ownership = account.internal_attributes['payphone_billing_cycle']
    # Existing paid periods retain access without a backfill or reassignment.
    return account.plan_id == payment.plan_id && account.plan_started_at == payment.period_start unless ownership
    return false unless ownership['payment_id'] == payment.id

    case ownership['state']
    when 'active'
      account.plan_id == payment.plan_id
    when 'expired'
      account.plan&.slug == 'gratis'
    end
  end
  private_class_method :owned?
end
