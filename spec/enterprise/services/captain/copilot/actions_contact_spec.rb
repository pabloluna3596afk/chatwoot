require 'rails_helper'

RSpec.describe Captain::Copilot::Actions do
  let(:account) { create(:account) }
  let(:user) { create(:user, :administrator, account: account) }
  let(:conversation) { create(:conversation, account: account, custom_attributes: { 'keep' => 'existing' }) }
  let(:contact) { conversation.contact }

  {
    text: ['hello', 1], number: [12.5, '12.5'], currency: [9.99, '9.99'], percent: [50, '50'],
    checkbox: [false, 'false'], date: %w[2026-11-30 2026-02-30], datetime: ['2026-11-30T12:00:00-05:00', 'tomorrow'],
    link: ['https://example.com', 'javascript:alert(1)'], list: %w[gold other], multi_list: [%w[gold silver], ['other']]
  }.each do |type, (valid, invalid)|
    it "validates #{type} using the account definition without coercion and preserves other values" do
      create(:custom_attribute_definition, account: account, attribute_model: :conversation_attribute,
                                           attribute_key: 'level', attribute_display_type: type, attribute_values: %w[gold silver])
      action = described_class.build('set_custom_attributes', account: account, user: user, arguments: { attributes: { level: valid } })
      expect(action.perform(conversation)).to eq(:applied)
      expect(conversation.reload.custom_attributes).to eq('keep' => 'existing', 'level' => valid)
      expect(action.perform(conversation)).to eq(:skipped)
      expect { described_class.build('set_custom_attributes', account: account, user: user, arguments: { attributes: { level: invalid } }) }
        .to raise_error(ArgumentError, /Invalid/)
    end
  end

  it 'rejects undefined, cross-account, formula, sensitive and local managed attributes' do
    create(:custom_attribute_definition, attribute_key: 'foreign')
    expect { described_class.build('set_contact_attributes', account: account, user: user, arguments: { attributes: { foreign: 'x' } }) }
      .to raise_error(ArgumentError, /Unknown/)
    create(:custom_attribute_definition, account: account, attribute_model: :contact_attribute, attribute_key: 'score',
                                         formula: { op: 'sum', source_attribute_key: 'value', source_model: 'conversation' })
    create(:custom_attribute_definition, account: account, attribute_model: :contact_attribute, attribute_key: 'api_token')
    create(:custom_attribute_definition, account: account, attribute_model: :conversation_attribute,
                                         attribute_key: Flows::StateSyncService::ATTR_ESTADO, attribute_display_type: :text)
    account.update!(appointment_attributes: { 'enabled_keys' => ['proxima_cita'] })
    create(:custom_attribute_definition, account: account, attribute_model: :contact_attribute,
                                         attribute_key: 'proxima_cita', attribute_display_type: :datetime)
    %w[score api_token proxima_cita].each do |key|
      expect { described_class.build('set_contact_attributes', account: account, user: user, arguments: { attributes: { key => 1 } }) }
        .to raise_error(ArgumentError, /Read-only/)
    end
    expect do
      described_class.build('set_custom_attributes', account: account, user: user,
                                                     arguments: { attributes: { Flows::StateSyncService::ATTR_ESTADO => 'x' } })
    end.to raise_error(ArgumentError, /Read-only/)
  end

  it 'writes contact attributes, labels and author-attributed notes through the existing paths' do
    create(:custom_attribute_definition, account: account, attribute_model: :contact_attribute, attribute_key: 'tier', attribute_display_type: :text)
    described_class.build('set_contact_attributes', account: account, user: user, arguments: { attributes: { tier: 'gold' } }).perform(contact)
    expect(contact.reload.custom_attributes['tier']).to eq('gold')
    create(:label, account: account, title: 'vip')
    described_class.build('add_contact_labels', account: account, user: user, arguments: { labels: ['vip'] }).perform(contact)
    expect(contact.reload.label_list).to eq(['vip'])
    described_class.build('add_contact_note', account: account, user: user, arguments: { content: 'Follow up' }).perform(contact)
    expect(contact.notes.sole).to have_attributes(content: 'Follow up', user_id: user.id)
    expect { described_class.build('add_contact_labels', account: account, user: user, arguments: { labels: ['foreign'] }) }
      .to raise_error(ArgumentError, /Unknown labels/)
  end

  it 'warns explicitly before blocking and unblocks idempotently' do
    block = described_class.build('block_contacts', account: account, user: user, arguments: {})
    expect(block.card([contact.id])).to include(warning: 'BLOCK_CONTACTS')
    expect(block.perform(contact)).to eq(:applied)
    expect(block.perform(contact)).to eq(:skipped)
    expect(contact.reload).to be_blocked
    unblock = described_class.build('unblock_contacts', account: account, user: user, arguments: {})
    expect(unblock.perform(contact)).to eq(:applied)
    expect(unblock.perform(contact)).to eq(:skipped)
    expect(contact.reload).not_to be_blocked
  end

  it 'applies the SLA through the normal model validations and existing feature gate' do
    policy = create(:sla_policy, account: account)
    expect { described_class.build('apply_sla', account: account, user: user, arguments: { sla_policy_id: policy.id }) }
      .to raise_error(ArgumentError, /not enabled/)
    account.enable_features!('sla')
    action = described_class.build('apply_sla', account: account, user: user, arguments: { sla_policy_id: policy.id })
    expect(action.perform(conversation)).to eq(:applied)
    expect(conversation.reload.sla_policy_id).to eq(policy.id)
    expect(action.perform(conversation)).to eq(:skipped)
    expect { described_class.build('apply_sla', account: account, user: user, arguments: { sla_policy_id: create(:sla_policy).id }) }
      .to raise_error(ArgumentError, /No SLA policy/)
  end
end
