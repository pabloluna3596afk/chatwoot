module Enterprise::Whatsapp::SendOnWhatsappService
  private

  def send_calendar_template_fallback
    return super unless message.additional_attributes.dig('calendar_notice', 'captain_reminder')

    cap = Captain::AppointmentReminders::TemplateFallback.new(message).reserve
    return fail_calendar_notice unless cap

    if Integrations::GoogleCalendar::CustomerNotice.fallback!(message)
      send_template_message
    else
      fail_calendar_notice
    end
  ensure
    release_failed_calendar_fallback(cap) if cap
  end

  # A failed fallback must pass permission, hours and quota checks again on a job retry.
  def release_failed_calendar_fallback(cap)
    return if message.reload.source_id.present?

    cap.release!
    message.update!(additional_attributes: message.additional_attributes.except('template_params'))
  end
end
