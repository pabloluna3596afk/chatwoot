class Captain::Tools::CancelAppointmentTool < Captain::Tools::BaseAppointmentTool
  description "Cancel one of the customer's own appointments. Get the id from appointment_list, ask the customer to confirm " \
              'the cancellation, then call it with customer_confirmed true.'
  parameter :event_id, type: 'string',
                       description: 'The id of the appointment, from appointment_list, or the customer\'s button reply text unchanged ' \
                                    '(e.g. "Cancelar cita")'
  parameter :customer_confirmed, type: 'boolean', description: 'true only if the customer explicitly confirmed the cancellation', required: false

  def perform(tool_context, event_id:, customer_confirmed: false)
    conversation, error = conversation_for(tool_context, maintenance: true)
    return error if error

    event_ref = resolve_event_id(conversation, event_id)
    event = own_appointments(conversation, conversation.contact).find { |item| item[:id] == event_ref.to_s }
    return translate('not_found') if event.blank?
    return translate('confirm_required') unless customer_confirmed?(customer_confirmed)

    cancel_event(conversation, event)
  rescue StandardError => e
    calendar_error_message(e)
  end

  private

  def cancel_event(conversation, event)
    event_service_for(event).destroy(
      event[:id],
      calendar_id: event.fetch(:calendar_id),
      note: translate('cancel_note', assistant: @assistant.name),
      require_local: true
    )
    log_tool_usage('cancel_appointment', conversation_id: conversation.id, event_id: event[:id])
    appointment_notice_text(conversation, event, :cancellation) ||
      translate('cancelled', time: format_time(Time.iso8601(event[:start])))
  end
end
