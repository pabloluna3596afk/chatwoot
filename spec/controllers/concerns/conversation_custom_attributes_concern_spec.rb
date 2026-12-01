require 'rails_helper'

RSpec.describe ConversationCustomAttributesConcern do
  self.use_transactional_tests = false
  include_context 'with an empty database after the example'

  let(:account) { create(:account) }
  let(:conversation) { create(:conversation, account: account, custom_attributes: { 'remove' => 'old', 'keep' => 'old' }) }
  let(:controller_class) do
    Class.new do
      include ConversationCustomAttributesConcern
      attr_reader :params

      def initialize(conversation, params)
        @conversation = conversation
        @params = params
      end
    end
  end

  %i[custom_attributes destroy_custom_attributes].each do |action|
    it "reloads and serializes #{action} against a concurrent committed patch" do
      ready = Queue.new
      start = Queue.new
      record_id = conversation.id
      worker = Thread.new do
        ActiveRecord::Base.connection_pool.with_connection do |connection|
          stale = Conversation.find(record_id)
          ready << connection.select_value('SELECT pg_backend_pid()')
          start.pop
          values = action == :custom_attributes ? { 'edited' => 'new' } : ['remove']
          controller_class.new(stale, { custom_attributes: values, merge: true }).public_send(action)
        end
      end
      pid = Timeout.timeout(10) { ready.pop }
      conversation.reload.with_lock do
        controller_class.new(conversation, { custom_attributes: { 'keep' => 'new', 'other_agent' => 'new' }, merge: true }).custom_attributes
        start << true
        Timeout.timeout(10) do
          loop do
            break if ActiveRecord::Base.connection.select_value("SELECT cardinality(pg_blocking_pids(#{Integer(pid)}))").positive?

            sleep 0.01
          end
        end
      end
      Timeout.timeout(10) { worker.value }
      expected = { 'keep' => 'new', 'other_agent' => 'new' }
      if action == :custom_attributes
        expected['remove'] = 'old'
        expected['edited'] = 'new'
      end
      expect(conversation.reload.custom_attributes).to eq(expected)
    ensure
      worker&.kill if worker&.alive?
      worker&.join
    end
  end
end
