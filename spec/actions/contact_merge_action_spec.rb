require 'rails_helper'

describe ContactMergeAction do
  subject(:contact_merge) { described_class.new(account: account, base_contact: base_contact, mergee_contact: mergee_contact).perform }

  let!(:account) { create(:account) }
  let!(:base_contact) do
    create(:contact, identifier: 'base_contact', email: 'old@old.com', phone_number: '', custom_attributes: { val_test: 'old', val_empty_old: '' },
                     account: account)
  end
  let!(:mergee_contact) do
    create(:contact, identifier: '', email: 'new@new.com', phone_number: '+12212345',
                     custom_attributes: { val_test: 'new', val_new: 'new', val_empty_new: '' }, account: account)
  end

  before do
    2.times.each do
      create(:conversation, contact: base_contact)
      create(:conversation, contact: mergee_contact)
      create(:message, sender: mergee_contact)
      create(:note, contact: mergee_contact, account: mergee_contact.account)
    end
  end

  describe '#perform' do
    it 'deletes mergee_contact' do
      contact_merge
      expect { mergee_contact.reload }.to raise_error(ActiveRecord::RecordNotFound)
    end

    it 'copies information from mergee contact to base contact' do
      contact_merge
      base_contact.reload
      expect(base_contact.identifier).to eq('base_contact')
      expect(base_contact.email).to eq('old@old.com')
      expect(base_contact.phone_number).to eq('+12212345')
      expect(base_contact.custom_attributes['val_test']).to eq('old')
      expect(base_contact.custom_attributes['val_new']).to eq('new')
      expect(base_contact.custom_attributes['val_empty_old']).to eq('')
      expect(base_contact.custom_attributes['val_empty_new']).to eq('')
    end

    context 'when base contact and merge contact are same' do
      it 'does not delete contact' do
        mergee_contact = base_contact
        contact_merge
        expect(mergee_contact.reload).not_to be_nil
      end
    end

    context 'when mergee contact has conversations' do
      it 'moves the conversations to base contact' do
        contact_merge
        expect(base_contact.conversations.count).to be 4
      end
    end

    context 'when mergee contact has contact inboxes' do
      it 'moves the contact inboxes to base contact' do
        contact_merge
        expect(base_contact.contact_inboxes.count).to be 4
      end
    end

    context 'when mergee contact has messages' do
      it 'moves the messages to base contact' do
        contact_merge
        expect(base_contact.messages.count).to be 2
      end
    end

    context 'when mergee contact has notes' do
      it 'moves the notes to base contact' do
        expect(base_contact.notes.count).to be 0
        expect(mergee_contact.notes.count).to be 2

        contact_merge

        expect(base_contact.reload.notes.count).to be 2
      end
    end

    context 'when the mergee has appointments and internal tasks' do
      it 'preserves appointments, tasks and CRM attributes on the surviving contact' do # rubocop:disable RSpec/MultipleExpectations
        conversation = create(:conversation, account: account, contact: mergee_contact)
        event = create(:calendar_event, contact: mergee_contact, conversation: conversation,
                                        calendar_connection: create(:calendar_connection, account: account))
        unlinked_event = create(:calendar_event, contact: mergee_contact, calendar_connection: event.calendar_connection,
                                                 appointment_status: 'cancelled', deleted_at: Time.current)
        task = InternalTask.create!(conversation: conversation, title: 'Follow up', metadata: { created_by_type: 'system' })
        mergee_contact.update!(document_number: '1234567890')

        contact_merge

        expect(event.reload.contact_id).to eq base_contact.id
        expect(event.conversation_id).to eq conversation.id
        expect(unlinked_event.reload.contact_id).to eq base_contact.id
        expect(unlinked_event.deleted_at).to be_present
        expect(task.reload.conversation_id).to eq conversation.id
        expect(task.conversation.reload.contact_id).to eq base_contact.id
        expect(task.events.where(event_type: 'created')).to exist
        expect(base_contact.reload.document_number).to eq '1234567890'
        expect(base_contact.custom_attributes['val_new']).to eq 'new'
        expect { mergee_contact.reload }.to raise_error(ActiveRecord::RecordNotFound)
      end
    end

    context 'when contacts belong to a different account' do
      it 'throws an exception' do
        new_account = create(:account)
        expect do
          described_class.new(account: new_account, base_contact: base_contact,
                              mergee_contact: mergee_contact).perform
        end.to raise_error('contact does not belong to the account')
      end
    end
  end
end
