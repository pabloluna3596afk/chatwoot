require 'rails_helper'
require 'timeout'

RSpec.describe Captain::DefaultAssistantProvisioner do
  self.use_transactional_tests = false

  include_context 'with an empty database after the example'

  %i[manual draft].each do |creation|
    it "observes a #{creation} creation committed first on an account without a plan" do
      account = create(:account)
      account.update!(settings: {})
      account.enable_features!('captain_integration', 'captain_integration_v2')
      account.update!(settings: { described_class::ELIGIBLE_KEY => true },
                      custom_attributes: { 'onboarding_version' => 2, 'onboarding_step' => 'assistant' })
      created = Queue.new
      release = Queue.new
      provisioner_pid = Queue.new
      creator = Thread.new do
        ActiveRecord::Base.connection_pool.with_connection do
          Account.transaction do
            instance = Account.find(account.id)
            assistant = if creation == :draft
                          Onboarding::CaptainDraftService.new(account: instance, name: 'Owner draft', goal: 'Help', tone: 'brief').perform
                        else
                          create(:captain_assistant, account: instance, name: 'Owner assistant')
                        end
            created << assistant.id
            release.pop
          end
        end
      end
      assistant_id = Timeout.timeout(15) { created.pop }
      provisioner = Thread.new do
        ActiveRecord::Base.connection_pool.with_connection do |connection|
          provisioner_pid << connection.select_value('SELECT pg_backend_pid()')
          described_class.new(account: Account.find(account.id)).perform
        end
      end
      Timeout.timeout(15) do
        pid = provisioner_pid.pop
        loop do
          break if ActiveRecord::Base.connection.select_value("SELECT cardinality(pg_blocking_pids(#{Integer(pid)}))").positive?

          sleep 0.01
        end
        release << true
        creator.value
        expect(provisioner.value).to eq(:already_visible)
      end
      expect(account.captain_assistants.pluck(:id)).to eq([assistant_id])
      expect(account.reload.settings[described_class::COMPLETED_KEY]).to be(true)
      # Explicit subsequent creation remains allowed under the unlimited contract.
      expect { create(:captain_assistant, account: account) }.to change(account.captain_assistants, :count).by(1)
    ensure
      [creator, provisioner].compact.each { |worker| worker.kill if worker.alive? }
      [creator, provisioner].compact.each(&:join)
    end
  end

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
