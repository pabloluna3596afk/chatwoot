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
      Whatsapp::SendOnWhatsappService.new(message: @message).perform if @message.source_id.blank?
    end
  end
end
