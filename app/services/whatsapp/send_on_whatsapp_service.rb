class Whatsapp::SendOnWhatsappService < Base::SendOnChannelService
  private

  def channel_class
    Channel::Whatsapp
  end

  def perform_reply
    if template_params.present?
      tag_contact_info_template_request
      return send_template_message
    end
    return send_contact_info_request if contact_info_request?

    return perform_calendar_notice if message.additional_attributes['calendar_notice'].present?
    return send_session_message if conversation.can_reply?

    message.update!(status: :failed, external_error: I18n.t('errors.whatsapp.message_outside_messaging_window'))
  rescue CustomExceptions::WhatsappContactInfoRequestError => e
    message.update!(status: :failed, external_error: e.message)
  end

  def perform_calendar_notice
    return send_calendar_template_fallback unless Integrations::GoogleCalendar::CustomerNotice.window_open?(conversation)

    send_calendar_session_message
  end

  def send_calendar_session_message
    send_session_message
    return unless message.source_id.blank? && message.additional_attributes['calendar_notice_error_code'] == 131_047

    send_calendar_template_fallback
  end

  def send_calendar_template_fallback
    return send_captain_template_fallback if captain_reminder_metadata.present?
    return send_template_message if Integrations::GoogleCalendar::CustomerNotice.fallback!(message)

    fail_calendar_notice
  end

  def send_captain_template_fallback
    cap = Captain::AppointmentReminders::TemplateFallback.new(message).reserve
    return fail_calendar_notice unless cap

    send_reserved_template_fallback(cap)
  rescue StandardError
    release_template_cap(cap)
    raise
  end

  def send_reserved_template_fallback(cap)
    return release_and_fail(cap) unless Integrations::GoogleCalendar::CustomerNotice.fallback!(message)

    send_template_message
    release_template_cap(cap)
  end

  def release_template_cap(cap)
    cap&.release! if cap && message.reload.source_id.blank?
  end

  def captain_reminder_metadata
    message.additional_attributes.dig('calendar_notice', 'captain_reminder')
  end

  def release_and_fail(cap)
    cap&.release!
    fail_calendar_notice
  end

  def fail_calendar_notice
    message.update!(status: :failed, external_error: I18n.t('errors.whatsapp.message_outside_messaging_window'))
  end

  def send_contact_info_request
    Whatsapp::ContactInfoRequestEligibilityService.new(
      conversation: message.conversation, message: message, delivery_mode: :interactive
    ).ensure_available!
    message_id = channel.send_contact_info_request(message.conversation.contact_inbox.source_id, message)
    message.update!(source_id: message_id) if message_id.present?
  end

  def send_template_message
    processor = Whatsapp::TemplateProcessorService.new(
      channel: channel,
      template_params: template_params,
      message: message
    )

    name, namespace, lang_code, processed_parameters = processor.call

    if name.blank?
      message.update!(status: :failed, external_error: I18n.t('errors.whatsapp.template_not_found'))
      return
    end

    message_id = channel.send_template(message.conversation.contact_inbox.source_id, {
                                         name: name,
                                         namespace: namespace,
                                         lang_code: lang_code,
                                         parameters: processed_parameters
                                       }, message)
    message.update!(source_id: message_id) if message_id.present?
  end

  def send_session_message
    message_id = channel.send_message(message.conversation.contact_inbox.source_id, message)
    message.update!(source_id: message_id) if message_id.present?
  end

  def template_params
    message.additional_attributes && message.additional_attributes['template_params']
  end

  def contact_info_request?
    message.content_attributes.dig('whatsapp_contact_info', 'type') == 'request'
  end

  def tag_contact_info_template_request
    eligibility = Whatsapp::ContactInfoRequestEligibilityService.new(
      conversation: message.conversation, message: message, delivery_mode: :template, template_params: template_params
    )
    return unless eligibility.request_contact_info_template?(template_params)

    message.conversation.contact_inbox.with_lock do
      eligibility.ensure_available!
      content_attributes = message.content_attributes.deep_dup
      content_attributes['whatsapp_contact_info'] = { 'type' => 'request', 'state' => 'pending', 'delivery_mode' => 'template' }
      message.update!(content_attributes: content_attributes)
    end
  end
end
