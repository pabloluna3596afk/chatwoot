module PayphoneBillingOwnership
  extend ActiveSupport::Concern

  included do
    before_update :record_payphone_plan_override, if: :will_save_change_to_plan_id?
  end

  private

  def record_payphone_plan_override
    previous = internal_attributes_in_database['payphone_billing_cycle']
    return if internal_attributes['payphone_billing_cycle'] != previous
    return unless payphone_payments.exists?(status: 'approved')

    event = {
      'from_plan_id' => plan_id_in_database, 'to_plan_id' => plan_id,
      'actor_id' => Current.user&.id, 'at' => Time.current.iso8601
    }
    self.internal_attributes = internal_attributes.merge(
      'payphone_billing_cycle' => { 'state' => 'overridden' },
      'payphone_plan_overrides' => internal_attributes.fetch('payphone_plan_overrides', []) + [event]
    )
  end
end
