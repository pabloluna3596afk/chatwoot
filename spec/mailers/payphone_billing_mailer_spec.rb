require 'rails_helper'

RSpec.describe PayphoneBillingMailer do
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

  it 'uses the configured grace deadline in both grace and downgrade notices' do
    InstallationConfig.create!(name: 'PAYPHONE_GRACE_DAYS', value: 5)
    travel_to(Time.zone.parse('2026-11-30 12:00:00')) do
      %w[grace_started downgraded_to_free].each do |event|
        body = described_class.with(account: account, payment: payment, event: event).notice.body.decoded

        expect(body).to include(I18n.l(Date.new(2027, 1, 4), locale: :en))
        expect(body).not_to include('3-day')
      end
    end
  end
end
