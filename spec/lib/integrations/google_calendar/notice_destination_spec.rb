require 'rails_helper'

RSpec.describe Integrations::GoogleCalendar::NoticeDestination do
  let(:account) { create(:account) }
  let(:admin) { create(:user, account: account, role: :administrator) }
  let(:contact) { create(:contact, account: account, phone_number: '+593990000099') }
  let(:channel) do
    create(:channel_whatsapp, account: account, provider: 'whatsapp_cloud', sync_templates: false, validate_provider_config: false)
  end
  let(:resolver) { described_class.new(account: account, user: admin, contact: contact) }

  it 'uses the latest conversation without creating another or choosing an older WhatsApp thread' do
    create(:conversation, account: account, contact: contact, inbox: channel.inbox, created_at: 1.day.ago)
    latest = create(:conversation, account: account, contact: contact)
    expect { expect(resolver.resolve).to eq(latest) }.not_to change(Conversation, :count)
  end

  it 'builds a WhatsApp destination without writing a conversation or contact inbox during preview' do
    channel
    destination = nil
    expect { destination = resolver.resolve }.not_to change(Conversation, :count)
    expect(destination).to be_new_record
    expect(destination.contact_inbox).to be_new_record
    expect(destination.contact_inbox.source_id).to eq('593990000099')
    expect(destination.inbox).to eq(channel.inbox)
    expect(destination.can_reply?).to be(false)
    expect { destination.save! }.to change(Conversation, :count).by(1).and change(ContactInbox, :count).by(1)
  end

  it 'does not choose an inbox outside the agent memberships' do
    channel
    agent = create(:user, account: account, role: :agent)
    expect(described_class.new(account: account, user: agent, contact: contact).resolve).to be_nil
  end

  it 'refuses the latest private conversation instead of falling back to an older accessible one' do
    agent = create(:user, account: account, role: :agent)
    create(:inbox_member, user: agent, inbox: channel.inbox)
    create(:conversation, account: account, contact: contact, inbox: channel.inbox, created_at: 1.day.ago)
    create(:conversation, account: account, contact: contact)
    expect { described_class.new(account: account, user: agent, contact: contact).resolve }.to raise_error(Pundit::NotAuthorizedError)
  end
end
