class Payphone::BillingPolicy
  DEFAULT_GRACE_DAYS = 3

  def self.grace_end(payment)
    days = Integer(InstallationConfig.find_by(name: 'PAYPHONE_GRACE_DAYS')&.value || DEFAULT_GRACE_DAYS)
    raise ArgumentError, 'PAYPHONE_GRACE_DAYS must be non-negative' if days.negative?

    payment.period_end + days.days
  end
end
