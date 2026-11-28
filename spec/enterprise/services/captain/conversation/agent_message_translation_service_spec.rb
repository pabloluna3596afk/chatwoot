require 'rails_helper'

RSpec.describe Captain::Conversation::AgentMessageTranslationService do
  let(:account) { create(:account) }
  let(:user) { create(:user, account: account) }
  let(:inbox) { create(:inbox, account: account) }
  let(:conversation) do
    create(:conversation, account: account, inbox: inbox, additional_attributes: { 'conversation_language' => 'fr' })
  end
  let(:message) do
    create(:message, account: account, inbox: inbox, conversation: conversation, message_type: :outgoing,
                     sender: user, content: 'Hello', content_attributes: { 'translation_pending' => true })
  end
  let(:translator) do
    instance_double(Captain::Conversation::TranslatorService, provider: 'captain', language: 'en', translate: 'Bonjour')
  end

  before do
    allow(Captain::Conversation::TranslatorService).to receive(:new).and_return(translator)
  end

  it 'translates a public agent reply and retains the original with provider metadata' do
    user.update!(ui_settings: { locale: 'en' })

    described_class.new(message: message).perform

    expect(message.reload.content).to eq('Bonjour')
    expect(message.translations).to eq('en' => 'Hello')
    expect(message.source_language).to eq('fr')
    expect(message.translation_provider).to eq('captain')
    expect(message.content_attributes).not_to have_key('translation_pending')
  end

  it 'leaves a private note unchanged' do
    private_note = create(:message, account: account, inbox: inbox, conversation: conversation,
                                    message_type: :outgoing, sender: user, private: true, content: 'Internal note')

    described_class.new(message: private_note).perform

    expect(translator).not_to have_received(:translate)
    expect(private_note.reload.content).to eq('Internal note')
  end

  it 'sends the original reply when translation raises, without leaving it pending' do
    allow(translator).to receive(:translate).and_raise(StandardError, 'provider unavailable')
    tracker = instance_double(ChatwootExceptionTracker, capture_exception: nil)
    allow(ChatwootExceptionTracker).to receive(:new).and_return(tracker)
    delivery = instance_double(Messages::SendEmailNotificationService, perform: nil)
    allow(Messages::SendEmailNotificationService).to receive(:new).with(message: message).and_return(delivery)

    SendReplyJob.perform_now(message.id)

    expect(delivery).to have_received(:perform)
    expect(message.reload.content).to eq('Hello')
    expect(message.content_attributes).to include('translation_status' => 'failed', 'translation_failed' => true)
    expect(message.content_attributes).not_to have_key('translation_pending')
  end

  it 'marks a failed detection when the conversation language is unknown' do
    conversation.update!(additional_attributes: {})
    create(:message, account: account, inbox: inbox, conversation: conversation, message_type: :incoming, content: 'Hi')
    allow(translator).to receive_messages(language: nil, failed?: true)

    described_class.new(message: message).perform

    expect(message.reload.content).to eq('Hello')
    expect(message.translation_failed).to be(true)
    expect(message.content_attributes).not_to have_key('translation_pending')
  end

  context 'with an email reply' do
    let(:inbox) { create(:inbox, account: account, channel: create(:channel_email, account: account)) }

    it 'translates agent blockquotes along with the reply' do
      reply = "Here is our policy:\n\n> Returns accepted within 30 days.\n\nI have approved your refund."
      message.update!(content: reply)

      described_class.new(message: message).perform

      expect(translator).to have_received(:translate).with(reply, 'fr')
    end

    it 'retains only the appended history after translation' do
      history = "> On Monday customer wrote:\n>\n> Where is my order?"
      message.update!(content: "It ships today.\n\n#{history}", content_attributes: { email_quote_appended: true })

      described_class.new(message: message).perform

      expect(translator).to have_received(:translate).with('It ships today.', 'fr')
      expect(message.reload.content).to eq("Bonjour\n\n#{history}")
    end

    it 'translates an agent quote when no history was appended' do
      reply = "> On Monday customer wrote:\n>\n> Where is my order?"
      message.update!(content: reply, content_attributes: { email_quote_appended: false })

      described_class.new(message: message).perform

      expect(translator).to have_received(:translate).with(reply, 'fr')
    end
  end
end
