class Payphone::ProviderEligibility
  def self.validate!(account)
    raise Payphone::ProviderConflict if shopify?(account)
    raise Payphone::StripeSubscriptionActive if stripe_subscription_active?(account)
  end

  def self.allowed?(account)
    !shopify?(account) && !stripe_subscription_active?(account)
  end

  def self.shopify?(account)
    account.internal_attributes['billing_provider'] == 'shopify'
  end

  def self.stripe_subscription_active?(account)
    attributes = account.custom_attributes
    return false if attributes['stripe_customer_id'].blank?

    attributes['subscription_status'].to_s == 'active' ||
      (attributes['subscription_ends_on'].present? && Time.zone.parse(attributes['subscription_ends_on']).future?)
  end
end
