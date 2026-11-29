require 'rails_helper'

RSpec.describe LegacyCopilotActionItem do
  let(:account) { create(:account) }
  let(:user) { create(:user, account: account) }
  let(:thread) { create(:captain_copilot_thread, account: account, user: user) }
  let(:contact) { create(:contact, account: account) }
  let(:label) { create(:label, account: account) }
  let(:service) { Captain::Copilot::ActionItemService.new(thread: thread, user: user) }

  it 'retains the historical table, ownership, events and wire payload after reloading' do
    item = service.propose(action_name: 'add_label', target_type: 'Contact', target_id: contact.id,
                           payload: { label_id: label.id }, turn_count: 1)
    historical = described_class.find(item.id)

    expect(described_class.table_name).to eq('copilot_action_items')
    expect(thread.copilot_action_items.find(item.id)).to eq(historical)
    expect(historical).to have_attributes(account_id: account.id, user_id: user.id)
    expect(historical.events.first.item).to eq(historical)
    expect(historical.push_event_data).to eq(item.push_event_data)
    expect(historical.expires_at).to be_within(1.second).of(24.hours.from_now)
  end

  it 'broadcasts the same event with the legacy record on creation and rejection' do
    dispatcher = Rails.configuration.dispatcher
    allow(dispatcher).to receive(:dispatch).and_call_original
    item = service.propose(action_name: 'add_label', target_type: 'Contact', target_id: contact.id,
                           payload: { label_id: label.id }, turn_count: 1)
    service.decide(item: item, decision: 'reject')

    expect(dispatcher).to have_received(:dispatch).with(
      Events::Types::COPILOT_ACTION_ITEM_CHANGED, anything, copilot_action_item: item
    ).twice
    expect(item.events.pluck(:event)).to eq(%w[proposed rejected])
  end
end
