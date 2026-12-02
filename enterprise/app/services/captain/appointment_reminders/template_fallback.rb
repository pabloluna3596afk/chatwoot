# Reserves a Captain template only after an already queued free-form notice cannot use the session window.
class Captain::AppointmentReminders::TemplateFallback
  def initialize(message)
    @message = message
  end

  def reserve
    assistant = @message.sender
    return unless assistant.allow_paid_templates?
    return unless Calendar::CustomerReminders::Schedule.sending_hours?(@message.account, Time.current)

    readiness = Captain::AppointmentReminders::Readiness.new(assistant, @message.conversation.inbox)
    return unless readiness.outside_window_reason.nil?
    return unless readiness.entry['name'] == @message.additional_attributes.dig('calendar_notice_template', 'name')

    cap = Captain::TemplateDailyCap.new(@message.account)
    cap.reserve! ? cap : nil
  end
end
