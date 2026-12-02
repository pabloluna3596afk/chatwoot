require 'rails_helper'

RSpec.describe Captain::AppointmentReminders::CustomerNotice do
  let(:account) { create(:account, locale: 'es') }
  let(:assistant) { create(:captain_assistant, account: account, config: { 'appointments' => {} }) }
  let(:channel) do
    create(:channel_whatsapp, account: account, provider: 'whatsapp_cloud', sync_templates: false,
                              validate_provider_config: false)
  end
  let(:contact) { create(:contact, account: account, name: 'Ana') }
  let(:conversation) { create(:conversation, account: account, inbox: channel.inbox, contact: contact) }
  let(:connection) do
    CalendarConnection.create!(account: account, provider: 'google', email: 'agenda@example.com', refresh_token: 'refresh',
                               access_token: 'access', access_token_expires_at: 1.hour.from_now)
  end
  let(:event) do
    connection.calendar_events.create!(
      account: account, external_calendar_id: 'cal-1', google_event_id: 'g-1', summary: 'Consulta',
      appointment_status: 'confirmed', booking_source: 'ai', conversation: conversation, contact: contact,
      start_at: 2.days.from_now, end_at: 2.days.from_now + 30.minutes
    )
  end
  let(:reminder) do
    Captain::AppointmentReminder.create!(
      account: account, calendar_event: event, captain_assistant: assistant, conversation: conversation,
      kind: 'reminder_1', scheduled_at: 1.hour.from_now
    )
  end

  it 'uses canonical calendar copy and keeps reminder occurrence metadata without paid template permission' do
    notice = described_class.new(reminder)

    expect(notice.text).to include('Ana', 'Consulta', 'te recordamos tu cita')
    expect(notice.text).not_to include('reprogramada')
    expect(notice.message_attributes({})).to include(
      'calendar_event_id' => event.id,
      'calendar_notice' => { 'reason' => 'reminder', 'captain_reminder' => {
        'kind' => 'reminder_1', 'scheduled_at' => reminder.scheduled_at.iso8601(6)
      } }
    )
  end

  it 'releases a failed template fallback and checks eligibility again on retry' do
    message = create(:message, account: account, inbox: channel.inbox, conversation: conversation, sender: assistant,
                               message_type: :outgoing, additional_attributes: {
                                 'calendar_notice' => { 'reason' => 'reminder', 'captain_reminder' => { 'kind' => 'reminder_1' } },
                                 'calendar_notice_template' => { 'name' => 'cita_recordatorio' }
                               })
    service = Whatsapp::SendOnWhatsappService.new(message: message)
    fallback = instance_double(Captain::AppointmentReminders::TemplateFallback)
    cap = instance_double(Captain::TemplateDailyCap, release!: true)
    allow(Captain::AppointmentReminders::TemplateFallback).to receive(:new).with(message).and_return(fallback)
    allow(fallback).to receive(:reserve).and_return(cap, nil)
    allow(service).to receive(:send_template_message) { message.update!(status: :failed) }
    allow(message.conversation).to receive(:can_reply?).and_return(false)

    service.perform
    expect(message.reload.additional_attributes['template_params']).to be_nil
    expect(cap).to have_received(:release!).once

    service.perform
    expect(fallback).to have_received(:reserve).twice
    expect(service).to have_received(:send_template_message).once
    expect(message.reload).to be_failed
  end
end
