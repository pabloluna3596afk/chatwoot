require 'rails_helper'
require 'timeout'

RSpec.describe Payphone::NotificationDelivery do
  self.use_transactional_tests = false
  include_context 'with an empty database after the example'

  it 'delivers a receipt once when two workers recover the same durable intent' do
    payment = PayphonePayment.create!(
      account: create(:account), user: create(:user), plan: Plan.create!(name: 'Starter', slug: 'starter'),
      client_transaction_id: SecureRandom.uuid, amount: 100, amount_without_tax: 100, amount_with_tax: 0,
      tax: 0, base_cents: 100, tax_cents: 0, commission_cents: 0
    )
    payment.transition_to!('approved', attributes: { paid_at: Time.current, period_start: Time.current, period_end: 30.days.from_now })
    payment.update!(status_history: payment.status_history + [{ 'event' => 'receipt_requested', 'delivery_pending' => true }])
    delivery = instance_double(ActionMailer::MessageDelivery, deliver_now: true)
    allow(PayphoneReceiptMailer).to receive(:with).and_return(instance_double(PayphoneReceiptMailer, receipt: delivery))
    ready = Queue.new
    start = Queue.new
    workers = Array.new(2) do
      Thread.new do
        ActiveRecord::Base.connection_pool.with_connection do
          stale = PayphonePayment.find(payment.id)
          ready << true
          start.pop
          described_class.call(stale)
        end
      end
    end
    Timeout.timeout(10) do
      2.times { ready.pop }
      2.times { start << true }
      workers.each(&:value)
    end

    expect(delivery).to have_received(:deliver_now).once
    expect(payment.reload.status_history.last['delivered_at']).to be_present
  ensure
    workers&.each { |worker| worker.kill if worker.alive? }
    workers&.each(&:join)
  end
end
