require 'rails_helper'
require Rails.root.join('db/migrate/20261130120000_create_copilot_workflow_action_items')

RSpec.describe CreateCopilotWorkflowActionItems do
  self.use_transactional_tests = false
  include_context 'with an empty database after the example'

  it 'migrates beside populated legacy proposals and events without changing their payload or expiry' do
    described_class.new.migrate(:down)
    account = create(:account)
    user = create(:user, :administrator, account: account)
    thread = create(:captain_copilot_thread, account: account, user: user)
    contact = create(:contact, account: account)
    label = create(:label, account: account)
    item = Captain::Copilot::ActionItemService.new(thread: thread, user: user).propose(
      action_name: 'add_label', target_type: 'Contact', target_id: contact.id, payload: { label_id: label.id }, turn_count: 1
    )
    payload = item.attributes
    events = item.events.map(&:attributes)

    described_class.new.migrate(:up)

    expect(item.reload.attributes).to eq(payload)
    expect(item.events.reload.map(&:attributes)).to eq(events)
    expect(item.expires_at).to be_within(2.seconds).of(24.hours.from_now)
    expect(CopilotActionItem.table_name).to eq('copilot_workflow_action_items')
    expect(CopilotActionItem.count).to eq(0)
    expect(ActiveRecord::Base.connection.indexes(:copilot_workflow_action_items).sole.unique).to be(true)
  ensure
    described_class.new.migrate(:up) unless ActiveRecord::Base.connection.table_exists?(:copilot_workflow_action_items)
  end
end
