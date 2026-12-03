require 'rails_helper'

RSpec.describe Integrations::GoogleCalendar::EventService, '#create' do
  let(:account) { create(:account, locale: 'es', customer_reminders_enabled: true) }
  let(:user) { create(:user, account: account, role: :administrator) }
  let(:contact) { create(:contact, account: account, name: 'Ana Pérez') }
  let(:connection) do
    CalendarConnection.create!(
      account: account, provider: 'google', email: 'agenda@example.com', refresh_token: 'refresh',
      access_token: 'access', access_token_expires_at: 1.hour.from_now, connected_by: user
    )
  end
  let(:client) { instance_double(Integrations::GoogleCalendar::Client) }
  let(:service) { described_class.new(account: account, user: user, connection: connection) }
  let(:body) { 'Hola {{nombre}}, tu cita "{{cita}}" quedó agendada para el {{fecha}} a las {{hora}}. ¿Confirmas tu asistencia?' }
  let(:templates) do
    [{ 'name' => 'cita_confirmacion', 'language' => 'es', 'status' => 'APPROVED', 'category' => 'UTILITY', 'parameter_format' => 'NAMED',
       'components' => [{ 'type' => 'BODY', 'text' => body }] }]
  end
  let(:channel) do
    create(:channel_whatsapp, account: account, provider: 'whatsapp_cloud', sync_templates: false, validate_provider_config: false,
                              message_templates: templates)
  end
  let(:conversation) { create(:conversation, account: account, inbox: channel.inbox, contact: contact) }
  let(:params) do
    { calendar_id: 'cal-1', summary: 'Consulta', start: '2030-01-15T10:00:00-05:00', end: '2030-01-15T10:30:00-05:00',
      contact_id: contact.id, conversation_id: conversation.display_id }
  end

  def google_event_for(id, kwargs)
    { 'id' => id, 'etag' => '"etag-1"', 'summary' => kwargs[:summary], 'start' => { 'dateTime' => kwargs[:start_at].iso8601 },
      'end' => { 'dateTime' => kwargs[:end_at].iso8601 } }
  end

  def sent_messages
    conversation.messages.where(message_type: :outgoing)
  end

  before do
    connection.connection_calendars.create!(account: account, external_id: 'cal-1', summary: 'Main', is_enabled: true)
    allow(Integrations::GoogleCalendar::Client).to receive(:new).and_return(client)
    allow(client).to receive(:list_events).and_return([])
    allow(client).to receive(:create_event) { |**kwargs| google_event_for('g-1', kwargs) }
    allow(client).to receive(:update_event) { |**kwargs| google_event_for(kwargs[:event_id], kwargs) }
    allow(client).to receive(:get_event) do |event_id:, **|
      record = connection.calendar_events.find_by!(google_event_id: event_id)
      google_event_for(event_id, summary: record.summary, start_at: record.start_at, end_at: record.end_at)
    end
  end

  after do
    Redis::Alfred.delete(format(Redis::RedisKeys::CALENDAR_BOOKING_LOCK, account_id: account.id, calendar_id: 'cal-1'))
    Redis::Alfred.delete(format(Redis::RedisKeys::CALENDAR_EVENT_LOCK, account_id: account.id, event_id: 'g-1'))
  end

  it 'creates a WhatsApp conversation only when saving an opted-in appointment without a thread' do
    channel
    contact.update!(phone_number: '+593990000099')
    input = { calendar_id: 'cal-1', summary: 'Consulta', start: '2030-01-15T10:00:00-05:00', end: '2030-01-15T10:30:00-05:00',
              contact_id: contact.id, send_whatsapp_template: true }
    expect { service.create(input) }.to change(Conversation, :count).by(1)
    destination = contact.conversations.last
    expect(connection.calendar_events.last.conversation).to eq(destination)
    expect(destination.messages.outgoing.last.additional_attributes.dig('template_params', 'name')).to eq('cita_confirmacion')
  end

  it 'sends the approved confirmation template, with the appointment values, when a person books from the conversation' do
    service.create(params.merge(send_to_contact: true))

    message = sent_messages.last
    expect(message.additional_attributes['template_params']).to include(
      'name' => 'cita_confirmacion', 'language' => 'es', 'category' => 'UTILITY', 'content_mode' => 'rendered',
      'processed_params' => { 'body' => { 'nombre' => 'Ana Pérez', 'cita' => 'Consulta', 'fecha' => '15/01/2030', 'hora' => '10:00' } }
    )
    expect(message.content).to eq('Hola Ana Pérez, tu cita "Consulta" quedó agendada para el 15/01/2030 a las 10:00. ¿Confirmas tu asistencia?')
    expect(message.sender).to eq(user)
  end

  it 'uses the existing approved template engine when the explicit WhatsApp option is on outside the reply window' do
    create(:message, conversation: conversation, account: account, inbox: channel.inbox, message_type: :incoming, created_at: 3.days.ago)

    expect { service.create(params.merge(send_whatsapp_template: true, send_to_contact: false)) }.to change(sent_messages, :count).by(1)
    expect(sent_messages.last.additional_attributes.dig('template_params', 'name')).to eq('cita_confirmacion')
  end

  it 'treats the explicit WhatsApp opt-out as authoritative over the legacy contact notice option' do
    expect { service.create(params.merge(send_whatsapp_template: false, send_to_contact: true)) }.not_to change(sent_messages, :count)
  end

  it 'does not render what the contact typed as Liquid' do
    contact.update!(name: '{{ account.name }}')

    service.create(params.merge(send_to_contact: true))

    expect(sent_messages.last.content).to start_with('Hola {{ account.name }},')
  end

  it 'does not send a notice or reminder when the person opted out' do
    record = nil
    expect { record = service.create(params.merge(send_to_contact: false)) }.not_to change(sent_messages, :count)
    expect(conversation.messages.activity).not_to exist
    expect(connection.calendar_events.find_by!(google_event_id: record[:id]).customer_reminder_status).to eq('skipped_opt_out')
  end

  it 'treats a missing send_to_contact value as an opt-out' do
    record = nil
    expect { record = service.create(params.except(:send_to_contact)) }.not_to change(sent_messages, :count)
    expect(conversation.messages.activity).not_to exist
    expect(connection.calendar_events.find_by!(google_event_id: record[:id]).customer_reminder_status).to eq('skipped_opt_out')
  end

  it 'sends the approved template when the person selected notice only' do
    expect { service.create(params.merge(send_to_contact: true)) }.to change(sent_messages, :count).by(1)
  end

  it 'sends it outside the 24-hour window, the only message Meta allows there' do
    create(:message, conversation: conversation, account: account, inbox: channel.inbox, message_type: :incoming, created_at: 3.days.ago)

    expect { service.create(params.merge(send_to_contact: true)) }.to change(sent_messages, :count).by(1)
    expect(sent_messages.last.additional_attributes['template_params']['name']).to eq('cita_confirmacion')
  end

  it 'sends it when the inbox is closed by its working hours' do
    channel.inbox.update!(working_hours_enabled: true)
    channel.inbox.working_hours.each { |hours| hours.update!(closed_all_day: true) }

    expect { service.create(params.merge(send_to_contact: true)) }.to change(sent_messages, :count).by(1)
  end

  it 'books without a notice when the appointment has no conversation' do
    expect { service.create(params.except(:conversation_id)) }.not_to change(Message, :count)
    expect(connection.calendar_events.count).to eq(1)
  end

  it 'does not send it again when the appointment is edited' do
    service.create(params)

    expect { service.update('g-1', params.merge(summary: 'Edited')) }.not_to(change(sent_messages, :count))
  end

  it 'uses a template instead of free text when a person explicitly notifies an edited appointment' do
    service.create(params)

    expect do
      service.update('g-1', params.merge(summary: 'Edited', appointment_status: 'pending_confirmation', send_whatsapp_template: true))
    end.to change(sent_messages, :count).by(1)
    expect(sent_messages.last.additional_attributes.dig('template_params', 'name')).to eq('cita_confirmacion')
  end

  %w[confirmed none].each do |status|
    it "does not notify a manual appointment saved as #{status}" do
      service.create(params)
      expect { service.update('g-1', params.merge(appointment_status: status, send_whatsapp_template: true)) }
        .not_to change(sent_messages, :count)
    end
  end

  it 'creates a manual appointment with an active notice as pending, even if the client supplied confirmed' do
    result = service.create(params.merge(appointment_status: 'confirmed', send_whatsapp_template: true))
    expect(result[:appointment_status]).to eq('pending_confirmation')
    expect(sent_messages.count).to eq(1)
  end

  %w[none pending_confirmation confirmed].each do |status|
    it "creates a confirmed appointment without a confirmation request despite the client supplying #{status}" do
      result = service.create(params.merge(appointment_status: status, send_whatsapp_template: false, send_google_invitation: false))

      expect(result[:appointment_status]).to eq('confirmed')
      expect(sent_messages).to be_empty
      expect(client).to have_received(:create_event).with(hash_including(attendee_email: nil))
    end
  end

  it 'does not invite a contact by email implicitly when no Google invitation was requested' do
    contact.update!(email: 'ana@example.com')

    result = service.create(params.merge(attendee_email: contact.email, include_meet: false))

    expect(result[:appointment_status]).to eq('confirmed')
    expect(client).to have_received(:create_event).with(hash_including(attendee_email: nil, include_meet: false))
    expect(sent_messages).to be_empty
  end

  it 'rejects a human Meet request without a Google invitation before calling Google' do
    expect { service.create(params.merge(include_meet: true, send_google_invitation: false)) }
      .to(raise_error do |error|
        expect(error.class.name).to eq('Whatsapp::TemplateComponentsBuilder::Invalid')
        expect(error.code).to eq('invalid_input')
      end)

    expect(client).not_to have_received(:create_event)
    expect(CalendarEvent.count).to eq(0)
  end

  it 'creates a pending appointment with only a Google invitation and sends no WhatsApp notice' do
    contact.update!(email: 'ana@example.com')

    result = service.create(params.merge(send_google_invitation: true, send_whatsapp_template: false))

    expect(result[:appointment_status]).to eq('pending_confirmation')
    expect(client).to have_received(:create_event).with(hash_including(attendee_email: contact.email))
    expect(sent_messages).to be_empty
  end

  it 'creates a pending appointment with an alternate invitation email and WhatsApp enabled' do
    contact.update!(email: nil)

    result = service.create(params.merge(send_google_invitation: true, attendee_email: 'alternate@example.com', send_whatsapp_template: true))

    expect(result[:appointment_status]).to eq('pending_confirmation')
    expect(client).to have_received(:create_event).with(hash_including(attendee_email: 'alternate@example.com'))
    expect(sent_messages.count).to eq(1)
  end

  it 'preserves Captain confirmation and invitation behavior without a human confirmation request' do
    contact.update!(email: 'ana@example.com')
    bot = create(:agent_bot, account: account)

    result = described_class.new(account: account, user: bot, connection: connection)
                            .create(params.merge(appointment_status: 'confirmed', include_meet: true))

    expect(result[:appointment_status]).to eq('confirmed')
    expect(client).to have_received(:create_event).with(hash_including(attendee_email: contact.email, include_meet: true))
    expect(sent_messages).to be_empty
  end

  context 'when the template is not approved' do
    let(:templates) { [{ 'name' => 'cita_confirmacion', 'language' => 'es', 'status' => 'PENDING' }] }

    it 'does not send or leave a missing-template note when opted out and still books the appointment' do
      expect(Conversations::ActivityMessageJob).to receive(:perform_later).once.with(
        conversation, hash_including(content: a_string_including('creó la cita "Consulta"'))
      )

      result = I18n.with_locale(:es) { service.create(params.merge(send_to_contact: false)) }
      expect(sent_messages.count).to eq(0)
      expect(result[:id]).to eq('g-1')
    end

    it 'books without free text and returns the missing-template action' do
      result = service.create(params.merge(send_to_contact: true))

      expect(sent_messages).to be_empty
      expect(result[:id]).to eq('g-1')
      expect(result[:customer_notice]).to include(
        status: 'not_sent', reason: 'template_unavailable',
        templates_path: "/app/accounts/#{account.id}/settings/templates"
      )
      expect(connection.calendar_events.last.activities.last.details['customer_notice']).to include('status' => 'not_sent')
    end
  end

  context 'with a linked confirmation version' do
    let(:templates) do
      [{ 'id' => 'confirm-v2', 'name' => 'confirmacion_v2', 'language' => 'es', 'status' => 'APPROVED', 'category' => 'UTILITY',
         'parameter_format' => 'NAMED', 'components' => [
           { 'type' => 'BODY', 'text' => body },
           { 'type' => 'BUTTONS', 'buttons' => %w[Confirmar Reagendar Cancelar].map { |label| { 'type' => 'QUICK_REPLY', 'text' => label } } }
         ] }]
    end

    it 'creates the appointment and queues its selected version with immutable reply actions' do
      channel.update!(provider_config: channel.provider_config.merge('business_account_id' => 'waba'))
      resources = Calendar::TemplateResources.new(account: account, function: :confirmation, language: 'es', channel: channel)
      resource = resources.link!(template_name: 'confirmacion_v2', remote_template_id: 'confirm-v2')
      result = service.create(params.merge(send_to_contact: true))
      expect(result[:customer_notice]).to eq(status: 'queued')
      expect(sent_messages.count).to eq(1)
      expect(sent_messages.last.additional_attributes.dig('template_params', 'name')).to eq('confirmacion_v2')
      expect(sent_messages.last.content_attributes['calendar_template_resource']).to include(
        'resource_id' => resource.id, 'version' => resource.contract_snapshot['version'],
        'actions' => { 'Confirmar' => 'confirm', 'Reagendar' => 'reschedule', 'Cancelar' => 'cancel' }
      )
    end
  end

  context 'when the template does not exist in the channel' do
    let(:templates) { [] }

    it 'does not send or leave a missing-template note when opted out' do
      expect(Conversations::ActivityMessageJob).to receive(:perform_later).once.with(
        conversation, hash_including(content: a_string_including('creó la cita "Consulta"'))
      )

      I18n.with_locale(:es) { service.create(params.merge(send_to_contact: false)) }

      expect(sent_messages.count).to eq(0)
    end
  end

  context 'when Meta has changed the category to MARKETING' do
    let(:templates) do
      [{ 'name' => 'cita_confirmacion', 'language' => 'es', 'status' => 'APPROVED', 'category' => 'MARKETING' }]
    end

    it 'keeps the booking, reports the missing notice and links its activity to Templates' do
      result = service.create(params.merge(send_to_contact: true))
      expect(result[:customer_notice][:status]).to eq('not_sent')
      expect(sent_messages).to be_empty
      expect(connection.calendar_events.count).to eq(1)
      expect(Conversations::ActivityMessageJob).to have_been_enqueued.with(
        conversation,
        hash_including(
          content_attributes: hash_including(
            'calendar_template_settings' => {
              'reason' => 'template_unavailable',
              'path' => "/app/accounts/#{account.id}/settings/templates"
            }
          )
        )
      )
    end
  end

  context 'when the conversation is not WhatsApp Cloud' do
    let(:conversation) { create(:conversation, account: account, contact: contact) }

    it 'sends nothing by default' do
      service.create(params)

      expect(sent_messages.count).to eq(0)
    end

    it 'keeps the free text for the notice-only option' do
      service.create(params.merge(send_to_contact: true))

      expect(sent_messages.last.content).to include('Consulta')
    end
  end

  it 'leaves the confirmation to Captain when Captain books' do
    bot = create(:agent_bot, account: account)

    described_class.new(account: account, user: bot, connection: connection).create(params)

    expect(sent_messages.count).to eq(0)
  end

  it 'does not mark appointments without a conversation or created by Captain as opted out' do
    connection.connection_calendars.create!(account: account, external_id: 'cal-2', summary: 'Other', is_enabled: true)
    allow(client).to receive(:create_event) do |**kwargs|
      google_event_for(kwargs[:calendar_id] == 'cal-1' ? 'g-1' : 'g-2', kwargs)
    end

    service.create(params.except(:conversation_id))
    described_class.new(account: account, user: create(:agent_bot, account: account), connection: connection)
                   .create(params.merge(calendar_id: 'cal-2'))
    expect(connection.calendar_events.order(:id).pluck(:customer_reminder_status)).to eq([nil, nil])
  end

  it 'never breaks the booking when the notice fails' do
    allow_any_instance_of(Integrations::GoogleCalendar::CustomerNotice).to receive(:deliver!).and_raise(StandardError, 'boom') # rubocop:disable RSpec/AnyInstance

    expect(service.create(params)[:id]).to eq('g-1')
  end
end
