require 'rails_helper'

RSpec.describe Payphone::NotificationDelivery do
  let(:account) { create(:account) }
  let(:user) { create(:user, account: account, role: :administrator) }
  let(:plan) { Plan.create!(name: 'Starter', slug: 'starter') }
  let(:payment) do
    PayphonePayment.create!(account: account, user: user, plan: plan, client_transaction_id: SecureRandom.uuid,
                            amount: 100, amount_without_tax: 100, amount_with_tax: 0, tax: 0,
                            base_cents: 100, tax_cents: 0, commission_cents: 0).tap do |record|
      record.transition_to!('approved', attributes: { paid_at: Time.current, period_start: Time.current, period_end: 30.days.from_now })
    end
  end

  it 'retries a receipt after delivery fails and does not deliver it again after success' do
    payment.update!(status_history: payment.status_history + [{ 'event' => 'receipt_requested', 'delivery_pending' => true }])
    delivery = instance_double(ActionMailer::MessageDelivery)
    mailer = instance_double(PayphoneReceiptMailer, receipt: delivery)
    allow(PayphoneReceiptMailer).to receive(:with).and_return(mailer)
    allow(delivery).to receive(:deliver_now).and_raise(Net::SMTPServerBusy.new('450 Temporary failure'))

    expect { described_class.call(payment) }.to raise_error(Net::SMTPServerBusy)
    expect(payment.reload.status_history.last['delivery_pending']).to be(true)

    allow(delivery).to receive(:deliver_now).and_return(true)
    described_class.call(payment)
    described_class.call(payment)

    expect(delivery).to have_received(:deliver_now).twice
    expect(payment.reload.status_history.last['delivered_at']).to be_present
    expect(payment.status).to eq('approved')
  end

  it 'keeps a billing notice pending until delivery succeeds' do
    account.update!(plan: plan, plan_started_at: payment.period_start,
                    internal_attributes: { 'payphone_billing_cycle' => { 'payment_id' => payment.id, 'state' => 'active' } })
    payment.update!(status_history: payment.status_history + [{ 'event' => 'grace_started', 'delivery_pending' => true }])
    delivery = instance_double(ActionMailer::MessageDelivery)
    mailer = instance_double(PayphoneBillingMailer, notice: delivery)
    allow(PayphoneBillingMailer).to receive(:with).and_return(mailer)
    allow(delivery).to receive(:deliver_now).and_raise(Net::SMTPServerBusy.new('450 Temporary failure'))

    expect { described_class.call(payment) }.to raise_error(Net::SMTPServerBusy)
    expect(payment.reload.status_history.last['delivery_pending']).to be(true)

    allow(delivery).to receive(:deliver_now).and_return(true)
    described_class.call(payment)
    described_class.call(payment)

    expect(delivery).to have_received(:deliver_now).twice
    expect(payment.reload.status_history.last['delivery_pending']).to be(false)
  end

  it 'cancels superseded billing notices without dropping the receipt' do
    payment.update!(status_history: payment.status_history + [
      { 'event' => 'grace_started', 'delivery_pending' => true },
      { 'event' => 'receipt_requested', 'delivery_pending' => true }
    ])
    account.update!(plan: Plan.create!(name: 'Manual', slug: 'manual'))
    expect(PayphoneBillingMailer).not_to receive(:with)
    delivery = instance_double(ActionMailer::MessageDelivery, deliver_now: true)
    allow(PayphoneReceiptMailer).to receive(:with).and_return(instance_double(PayphoneReceiptMailer, receipt: delivery))

    described_class.call(payment)

    expect(payment.reload.status_history[-2]['cancelled_at']).to be_present
    expect(payment.status_history.last['delivered_at']).to be_present
    described_class.call(payment)
    expect(delivery).to have_received(:deliver_now).once
  end

  it 'commits the delivered receipt even if a later notice fails' do
    account.update!(plan: plan, plan_started_at: payment.period_start,
                    internal_attributes: { 'payphone_billing_cycle' => { 'payment_id' => payment.id, 'state' => 'active' } })
    payment.update!(status_history: payment.status_history + [
      { 'event' => 'receipt_requested', 'delivery_pending' => true },
      { 'event' => 'grace_started', 'delivery_pending' => true }
    ])
    receipt = instance_double(ActionMailer::MessageDelivery, deliver_now: true)
    notice = instance_double(ActionMailer::MessageDelivery)
    allow(PayphoneReceiptMailer).to receive(:with).and_return(instance_double(PayphoneReceiptMailer, receipt: receipt))
    allow(PayphoneBillingMailer).to receive(:with).and_return(instance_double(PayphoneBillingMailer, notice: notice))
    allow(notice).to receive(:deliver_now).and_raise(Net::SMTPServerBusy.new('450 Temporary failure'))

    expect { described_class.call(payment) }.to raise_error(Net::SMTPServerBusy)
    expect(payment.reload.status_history[-2]['delivered_at']).to be_present
    expect(payment.status_history.last['delivery_pending']).to be(true)

    allow(notice).to receive(:deliver_now).and_return(true)
    described_class.call(payment)

    expect(receipt).to have_received(:deliver_now).once
    expect(payment.reload.status_history.last['delivered_at']).to be_present
  end
end
