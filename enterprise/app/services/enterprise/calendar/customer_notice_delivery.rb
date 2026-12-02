module Enterprise::Calendar::CustomerNoticeDelivery
  private

  def current_notice?(event)
    identity = @message.additional_attributes.dig('calendar_notice', 'captain_reminder')
    return super unless identity

    reminder = event.appointment_reminders.find_by(kind: identity.fetch('kind'))
    reminder&.status == 'sent' && reminder.scheduled_at.iso8601(6) == identity.fetch('scheduled_at')
  end
end
