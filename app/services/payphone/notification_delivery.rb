class Payphone::NotificationDelivery
  def self.call(payment)
    events = payment.status_history.filter_map { |entry| entry['event'] if entry['delivery_pending'] }
    events.each do |event|
      payment.with_lock do
        entry = payment.status_history.find { |item| item['event'] == event }
        next unless entry['delivery_pending']

        payment.account.with_lock { deliver(payment, entry) }
      end
    end
  end

  def self.deliver(payment, entry)
    account = payment.account
    if entry['event'] == 'receipt_requested'
      PayphoneReceiptMailer.with(account: account, payment: payment).receipt.deliver_now
    elsif Payphone::BillingCycle.current_for(account.reload)&.id != payment.id
      entry['cancelled_at'] = Time.current.iso8601
    else
      return if account.administrators.none?

      deliver_notice(payment, entry.fetch('event'))
    end
    entry['delivered_at'] = Time.current.iso8601 unless entry['cancelled_at']
    entry['delivery_pending'] = false
    payment.save!
  end

  def self.deliver_notice(payment, event)
    PayphoneBillingMailer.with(account: payment.account, payment: payment, event: event).notice.deliver_now
  end
  private_class_method :deliver, :deliver_notice
end
