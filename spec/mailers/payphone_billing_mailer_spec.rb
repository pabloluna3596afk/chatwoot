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
    # Production and staging enable English fallbacks for locale date formats.
    original_backend = I18n.backend
    original_fallbacks = I18n.fallbacks
    I18n.backend = original_backend.dup.extend(I18n::Backend::Fallbacks)
    I18n.fallbacks = [I18n.default_locale]
    with_modified_env FRONTEND_URL: 'http://localhost:3000' do
      example.run
    end
  ensure
    I18n.backend = original_backend
    I18n.fallbacks = original_fallbacks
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

  events = %w[renewal_reminder_7 renewal_reminder_3 renewal_reminder_1 grace_started downgraded_to_free]
  %i[en es].each do |locale|
    it "renders the plan and dates without unresolved variables in #{locale}" do
      account.update!(locale: locale.to_s)
      travel_to(Time.zone.parse('2026-12-02 12:00:00')) do
        events.each do |event|
          mail = described_class.with(account: account, payment: payment, event: event).notice

          expect(mail.subject).not_to include('Translation missing', '%{')
          expect(mail.body.decoded).to include('Starter')
          expect(mail.body.decoded).not_to include('Translation missing', '%{')
          next unless event.end_with?('_7', '_3')

          expect(mail.body.decoded).to include(locale == :en ? '30 days' : '30 días')
        end
      end
    end
  end
end
