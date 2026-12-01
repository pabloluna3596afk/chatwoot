require 'rails_helper'
require 'timeout'

RSpec.describe PayphonePayment do
  self.use_transactional_tests = false
  include_context 'with an empty database after the example'

  it 'revalidates a stale expiration after another Postgres connection approves the payment' do
    payment = described_class.create!(
      account: create(:account), user: create(:user), plan: Plan.create!(name: 'Starter', slug: 'starter'),
      client_transaction_id: SecureRandom.uuid, amount: 100, amount_without_tax: 100, amount_with_tax: 0,
      tax: 0, base_cents: 100, tax_cents: 0, commission_cents: 0
    )
    ready = Queue.new
    result = Queue.new
    worker = nil

    payment.with_lock do
      worker = Thread.new do
        ActiveRecord::Base.connection_pool.with_connection do |connection|
          stale = described_class.find(payment.id)
          ready << connection.select_value('SELECT pg_backend_pid()')
          begin
            stale.transition_to!('expired')
            result << :overwritten
          rescue ArgumentError => e
            result << e.message
          end
        end
      end
      Timeout.timeout(10) do
        pid = ready.pop
        loop do
          break if ActiveRecord::Base.connection.select_value("SELECT wait_event_type FROM pg_stat_activity WHERE pid = #{Integer(pid)}") == 'Lock'

          sleep 0.01
        end
      end
      payment.transition_to!('approved', attributes: { paid_at: Time.current, period_start: Time.current, period_end: 30.days.from_now })
    end

    Timeout.timeout(10) { worker.value }
    expect(result.pop).to eq('Invalid Payphone payment transition: approved -> expired')
    expect(payment.reload.status).to eq('approved')
    expect(payment.status_history.map { |entry| entry['to'] }).to eq(%w[pending approved])
  ensure
    worker&.kill if worker&.alive?
    worker&.join
  end
end
