require 'rails_helper'
require 'timeout'

RSpec.describe Captain::DefaultAssistantProvisioner do
  self.use_transactional_tests = false

  include_context 'with an empty database after the example'

  it 'serializes two simultaneous first provisions using independent database connections' do
    plan = Plan.create!(name: 'Concurrent', slug: 'concurrent-default', feature_keys: ['automations'], max_captain_assistants: 1)
    account = create(:account, plan: plan)
    # Persist activation without callbacks so both first provisioning attempts start together.
    account.enable_features('captain_integration')
    account.update_columns(feature_flags: account.feature_flags) # rubocop:disable Rails/SkipsModelValidations
    ready = Queue.new
    start = Queue.new
    workers = Array.new(2) do
      Thread.new do
        ActiveRecord::Base.connection_pool.with_connection do
          instance = Account.find(account.id)
          ready << true
          start.pop
          described_class.new(account: instance).perform
        end
      end
    end
    results = Timeout.timeout(15) do
      2.times { ready.pop }
      2.times { start << true }
      workers.map(&:value)
    end
    expect(results).to contain_exactly(:created, :completed)
    expect(account.captain_assistants.count).to eq(1)
    expect(account.reload.settings[described_class::COMPLETED_KEY]).to be(true)
  ensure
    workers&.each { |worker| worker.kill if worker.alive? }
    workers&.each(&:join)
  end
end
