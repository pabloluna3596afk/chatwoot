require 'rails_helper'

RSpec.describe Payphone::BillingLifecycle do
  let(:account) { create(:account) }
  let(:user) { create(:user, account: account, role: :administrator) }
  let(:plan) { Plan.create!(name: 'Growth', slug: 'growth', price_monthly: 149, is_active: true, is_public: true) }
  let(:free_plan) { Plan.create!(name: 'Gratis', slug: 'gratis', price_monthly: 0, is_active: true, is_public: true) }
  let(:period_end) { Time.zone.parse('2026-11-20 18:00:00') }
  let(:payment) do
    PayphonePayment.create!(account: account, user: user, plan: plan, client_transaction_id: SecureRandom.uuid,
                            amount: 100, amount_without_tax: 100, amount_with_tax: 0, tax: 0,
                            base_cents: 100, tax_cents: 0, commission_cents: 0).tap do |record|
      record.transition_to!('approved', attributes: {
                              paid_at: period_end - 30.days, period_start: period_end - 30.days,
                              period_end: period_end, confirmed_at: period_end - 30.days
                            })
    end
  end
  let(:delivery) { instance_double(ActionMailer::MessageDelivery, deliver_now: true) }
  let(:mailer) { instance_double(PayphoneBillingMailer, notice: delivery) }

  around do |example|
    perform_enqueued_jobs(only: Payphone::DeliverNotificationsJob) { example.run }
  end

  before do
    free_plan
    account.update!(plan: plan, plan_started_at: payment.period_start,
                    internal_attributes: { 'payphone_billing_cycle' => { 'payment_id' => payment.id, 'state' => 'active' } })
    allow(PayphoneBillingMailer).to receive(:with).and_return(mailer)
  end

  it 'sends the 7, 3, and 1 day reminders once using Guayaquil calendar dates' do
    [7, 3, 1].each do |days|
      travel_to(period_end - days.days + 2.hours) do
        described_class.call
        described_class.call
      end
    end

    reminders = payment.reload.status_history.filter_map { |entry| entry['event'] if entry['event']&.start_with?('renewal_reminder_') }
    expect(reminders).to contain_exactly('renewal_reminder_7', 'renewal_reminder_3', 'renewal_reminder_1')
    expect(PayphoneBillingMailer).to have_received(:with).exactly(3).times
  end

  it 'keeps the paid plan during the three-day grace period and downgrades once afterward' do
    travel_to(period_end + 1.day) do
      described_class.call
      expect(account.reload.plan_id).to eq(plan.id)
      expect(payment.reload.status_history.map { |entry| entry['event'] }).to include('grace_started')
    end

    travel_to(period_end + 3.days - 1.minute) do
      described_class.call
      expect(account.reload.plan_id).to eq(plan.id)
    end

    travel_to(period_end + 3.days) do
      described_class.call
      described_class.call
      expect(account.reload.plan_id).to eq(free_plan.id)
      expect(account.current_usage_period.plan_id).to eq(free_plan.id)
      expect(payment.reload.status_history.map { |entry| entry['event'] }).to include('downgraded_to_free')
      expect(PayphoneBillingMailer).to have_received(:with).with(account: account, payment: payment, event: 'downgraded_to_free').once
    end
  end

  context 'with successive paid periods' do
    let(:renewal) do
      PayphonePayment.create!(payment.attributes.slice('account_id', 'user_id', 'plan_id', 'amount', 'amount_without_tax',
                                                       'amount_with_tax', 'tax', 'base_cents', 'tax_cents', 'commission_cents')
                                    .merge(client_transaction_id: SecureRandom.uuid)).tap do |record|
        record.transition_to!('approved', attributes: {
                                paid_at: period_end, period_start: period_end, period_end: period_end + 30.days
                              })
      end
    end

    before do
      account.update!(plan_started_at: renewal.period_start,
                      internal_attributes: { 'payphone_billing_cycle' => { 'payment_id' => renewal.id, 'state' => 'active' } })
    end

    it 'lets only the latest paid period decide notices and grace access' do
      travel_to(renewal.period_end + 1.day) { described_class.call }

      expect(account.reload.plan_id).to eq(plan.id)
      expect(payment.reload.status_history.pluck('event')).not_to include('grace_started', 'downgraded_to_free')
      expect(renewal.reload.status_history.pluck('event')).to include('grace_started')

      travel_to(renewal.period_end + 3.days) { described_class.call }
      expect(account.reload.plan_id).to eq(free_plan.id)
      expect(renewal.reload.status_history.pluck('event')).to include('downgraded_to_free')
    end

    it 'does not send old grace notices while a renewal is active' do
      travel_to(period_end + 1.day) { described_class.call }

      expect(PayphoneBillingMailer).not_to have_received(:with)
      expect(payment.reload.status_history.pluck('event')).not_to include('grace_started')
    end
  end

  it 'preserves a plan granted by an operator, including a return to the same plan' do
    other_plan = Plan.create!(name: 'Operator plan', slug: 'operator')
    account.update!(plan: other_plan)
    account.update!(plan: plan)

    travel_to(period_end + 4.days) { described_class.call }

    expect(account.reload.plan_id).to eq(plan.id)
    expect(account.internal_attributes.fetch('payphone_plan_overrides').size).to eq(2)
    expect(PayphoneBillingMailer).not_to have_received(:with)
  end

  it 'preserves access managed by another provider' do
    account.update!(custom_attributes: { 'stripe_customer_id' => 'cus_123', 'subscription_status' => 'active' })

    travel_to(period_end + 4.days) { described_class.call }

    expect(account.reload.plan_id).to eq(plan.id)
    expect(PayphoneBillingMailer).not_to have_received(:with)
  end

  it 'recognizes an existing paid period without ownership metadata' do
    account.update!(internal_attributes: account.internal_attributes.except('payphone_billing_cycle'))

    travel_to(period_end + 1.day) { described_class.call }

    expect(account.reload.plan_id).to eq(plan.id)
    expect(payment.reload.status_history.pluck('event')).to include('grace_started')
  end

  it 'honors a configured five-day grace period' do
    InstallationConfig.create!(name: 'PAYPHONE_GRACE_DAYS', value: 5)

    travel_to(period_end + 4.days) { described_class.call }
    expect(account.reload.plan_id).to eq(plan.id)

    travel_to(period_end + 5.days) { described_class.call }
    expect(account.reload.plan_id).to eq(free_plan.id)
  end

  it 'allows zero grace days' do
    InstallationConfig.create!(name: 'PAYPHONE_GRACE_DAYS', value: 0)

    travel_to(period_end) { described_class.call }

    expect(account.reload.plan_id).to eq(free_plan.id)
  end

  it 'recovers a committed billing notice when enqueueing fails' do
    allow(Payphone::DeliverNotificationsJob).to receive(:perform_later).and_raise(Redis::CannotConnectError)

    travel_to(period_end) do
      expect { described_class.call }.to raise_error(Redis::CannotConnectError)
      expect(payment.reload.status_history.last).to include('event' => 'grace_started', 'delivery_pending' => true)

      allow(Payphone::DeliverNotificationsJob).to receive(:perform_later).and_call_original
      Payphone::RetryNotificationsJob.perform_now
    end

    expect(payment.reload.status_history.last['delivered_at']).to be_present
    expect(PayphoneBillingMailer).to have_received(:with).once
  end
end
