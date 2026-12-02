# Shares the appointment copy and WhatsApp delivery metadata with calendar notices.
class Captain::AppointmentReminders::CustomerNotice
  LEGACY_TEMPLATE_PARAMS = Captain::AppointmentReminders::Readiness::LEGACY_TEMPLATE_PARAMS

  def initialize(reminder, now: Time.current)
    @reminder = reminder
    @now = now
  end

  def text
    return template_copy(readiness.entry).last if readiness.entry

    calendar_notice.chat_text
  rescue Variables::DeliveryRenderer::Error, Captain::TemplateMessage::MappingMismatch
    calendar_notice.chat_text
  end

  def message_attributes(additional_attributes)
    channel = conversation.inbox.channel
    return {} unless channel.is_a?(Channel::Whatsapp) && channel.provider == 'whatsapp_cloud'

    template = additional_attributes['template_params'] || fallback_template_params
    attributes = {
      'calendar_event_id' => event.id,
      'calendar_notice' => { 'reason' => 'reminder', 'captain_reminder' => {
        'kind' => @reminder.kind, 'scheduled_at' => @reminder.scheduled_at.iso8601(6)
      } }
    }
    attributes['calendar_notice_template'] = template if template
    attributes
  end

  def template_copy(entry)
    drops = Captain::TemplateMessage.drops(conversation, assistant, appointment: appointment_format.drop)
    Captain::TemplateMessage.build(entry, settings.template_reminder['processed_params'], drops,
                                   fallback: LEGACY_TEMPLATE_PARAMS)
  end

  private

  def fallback_template_params
    return unless assistant.allow_paid_templates?
    return if readiness.outside_window_reason || Captain::TemplateDailyCap.new(account, now: @now).exhausted?

    template_copy(readiness.entry).first
  rescue Variables::DeliveryRenderer::Error, Captain::TemplateMessage::MappingMismatch
    nil
  end

  def calendar_notice
    Integrations::GoogleCalendar::CustomerNotice.new(
      conversation: conversation, record: event, timezone: timezone.name, reason: :reminder, in_chat: true
    )
  end

  def readiness
    @readiness ||= Captain::AppointmentReminders::Readiness.new(assistant, conversation.inbox)
  end

  def appointment_format
    @appointment_format ||= Captain::AppointmentReminders::Format.new(event, locale: account.locale, zone: timezone)
  end

  def timezone
    @timezone ||= Integrations::GoogleCalendar::Timezone.for(account)
  end

  def settings
    assistant.appointments
  end

  def event
    @reminder.calendar_event
  end

  def assistant
    @reminder.captain_assistant
  end

  def conversation
    @reminder.conversation
  end

  def account
    @reminder.account
  end
end
