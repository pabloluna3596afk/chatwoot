require 'rails_helper'

RSpec.describe PayphoneReceiptMailer do
  let(:account) { create(:account) }
  let(:user) { create(:user, account: account, role: :administrator) }
  let(:payment) do
    PayphonePayment.create!(account: account, user: user, plan: Plan.create!(name: 'Starter', slug: 'starter'),
                            client_transaction_id: SecureRandom.uuid, amount: 100, amount_without_tax: 100,
                            amount_with_tax: 0, tax: 0, base_cents: 100, tax_cents: 0, commission_cents: 0).tap do |record|
      record.transition_to!('approved', attributes: { paid_at: Time.current, period_start: Time.current, period_end: 30.days.from_now })
    end
  end

  around do |example|
    with_modified_env FRONTEND_URL: 'http://localhost:3000' do
      example.run
    end
  end

  it 'propagates receipt delivery failures so the durable intent can retry' do
    delivery = described_class.with(account: account, payment: payment).receipt
    allow(delivery.message.delivery_method).to receive(:deliver!).and_raise(Net::SMTPServerBusy.new('450 Temporary failure'))

    expect { delivery.deliver_now }.to raise_error(Net::SMTPServerBusy)
  end

  it 'propagates billing notice delivery failures so the durable intent can retry' do
    delivery = PayphoneBillingMailer.with(account: account, payment: payment, event: 'grace_started').notice
    allow(delivery.message.delivery_method).to receive(:deliver!).and_raise(Net::SMTPServerBusy.new('450 Temporary failure'))

    expect { delivery.deliver_now }.to raise_error(Net::SMTPServerBusy)
  end
end
