# Queue retries for the same appointment notice share the event lock and persisted provider id.
class Calendar::CustomerNoticeDelivery
  def initialize(message)
    @message = message
  end

  def perform
    event = @message.account.calendar_events.where(conversation_id: @message.conversation_id)
                    .find(@message.additional_attributes.fetch('calendar_event_id'))
    event.with_lock do
      @message.reload
      next unless current_captain_reminder?(event)

      Whatsapp::SendOnWhatsappService.new(message: @message).perform if @message.source_id.blank?
    end
  end

  private

  def current_captain_reminder?(event)
    identity = @message.additional_attributes.dig('calendar_notice', 'captain_reminder')
    return true unless identity

    reminder = event.appointment_reminders.find_by(kind: identity.fetch('kind'))
    reminder&.status == 'sent' && reminder.scheduled_at.iso8601(6) == identity.fetch('scheduled_at')
  end
end
