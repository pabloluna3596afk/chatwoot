class Integrations::GoogleCalendar::CustomerNotice
  DATE_FORMATS = { 'es' => '%d/%m/%Y', 'en' => '%m/%d/%Y' }.freeze

  def initialize(conversation:, record:, timezone:, sender: nil, template_name: Calendar::ActivationKit::TEMPLATE_NAME, reason: nil, in_chat: false)
    @in_chat = in_chat
    @reason = reason&.to_s || Calendar::TemplateDefinitions::FUNCTIONS.key(template_name)
    @template_name = Calendar::TemplateDefinitions::FUNCTIONS.fetch(@reason, template_name)
    @conversation = conversation
    @sender = sender
    @record = record
    @timezone = timezone
  end

  def whatsapp_cloud?
    channel.is_a?(Channel::Whatsapp) && channel.provider == 'whatsapp_cloud'
  end

  # The requested approved template of this channel, or nil while it is missing, pending or rejected.
  def template
    return if free_only?

    @template ||= resources.resolve
  end

  # Strict boundary shared by preview, queue creation and delivery (not Conversation#can_reply?'s rounded window).
  def self.window_open?(conversation)
    incoming = conversation.last_incoming_message
    incoming.present? && incoming.created_at > 24.hours.ago
  end

  def chat_text
    rendered_body(body_values)
  end

  def preview_template
    return unless whatsapp_cloud? && (template || free_only?)

    components = Array(template&.fetch('components', [])).reject { |item| %w[BODY BUTTONS].include?(item['type']) }
    components << { 'type' => 'BODY', 'text' => body_text }
    components << { 'type' => 'BUTTONS', 'buttons' => snapshot.fetch('actions').keys.map { |text| { 'type' => 'QUICK_REPLY', 'text' => text } } }
    (template || { 'language' => language }).merge('components' => components)
  end

  def deliver!(additional_attributes: {})
    return false unless whatsapp_cloud? && (template || free_only?)

    @record.with_lock do
      free = self.class.window_open?(@conversation)
      next false if free_only? && !free
      identity = notice_identity(additional_attributes)
      next true if notice_exists?(identity)

      create_message(additional_attributes, identity, free)
      true
    end
  end

  # Same persisted message, only on a proven window error and never after Meta assigned an id.
  def self.fallback!(message)
    params = message.additional_attributes['calendar_notice_template']
    return false if message.source_id.present? || params.blank? || message.additional_attributes['template_params'].present?

    message.update!(content_type: :text, status: :sent, external_error: nil,
                    content_attributes: message.content_attributes.except('items'),
                    additional_attributes: message.additional_attributes.merge('template_params' => params))
    true
  end

  private

  # Reminder identity includes the scheduled start and attempt claim; moves and released claims may be reminded again.
  def notice_identity(additional_attributes)
    identity = { 'reason' => @reason }
    identity.merge!(additional_attributes.fetch('customer_reminder')) if additional_attributes['customer_reminder']
    identity['start_at'] = @record.start_at.iso8601(6) if @reason == 'reschedule'
    identity
  end

  def notice_exists?(identity)
    existing = @conversation.messages.outgoing.where("additional_attributes ->> 'calendar_event_id' = ?", @record.id.to_s)
                            .where('additional_attributes @> ?', { 'calendar_notice' => identity }.to_json)
    existing = existing.where.not(status: :failed) if @reason == 'reminder'
    existing.exists?
  end

  def create_message(additional_attributes, identity, free)
    values = body_values
    source = snapshot
    attributes = { 'calendar_template_resource' => source }
    items = source.fetch('actions').keys.map { |label| { 'value' => label, 'title' => label } }
    attributes['items'] = items if free && items.any?
    metadata = additional_attributes.merge('calendar_event_id' => @record.id, 'calendar_notice' => identity)
    metadata['calendar_notice_template'] = template_params(values) if template && !free_only?
    metadata['template_params'] = template_params(values) unless free
    message = @conversation.messages.new(
      account_id: @conversation.account_id, inbox_id: @conversation.inbox_id, message_type: :outgoing, sender: @sender,
      content: rendered_body(values), content_type: attributes['items'] ? :input_select : :text,
      content_attributes: attributes, additional_attributes: metadata
    )
    message.variables_resolved!
    message.save!
  end

  def free_only?
    @in_chat || %w[booking reschedule].include?(@reason)
  end

  def snapshot
    return resources.message_snapshot(template) unless free_only?

    { 'function' => @reason, 'language' => language, 'actions' => {} }
  end

  def resources
    @resources ||= Calendar::TemplateResources.new(
      account: @conversation.account, function: Calendar::TemplateDefinitions::FUNCTIONS.key(@template_name),
      language: language, channel: channel
    )
  end

  def channel
    @conversation.inbox.channel
  end

  def language
    @language ||= Calendar::ActivationKit.new(@conversation.account).language
  end

  def zone
    @zone ||= Time.find_zone!(@timezone)
  end

  def body_values
    start = @record.start_at.in_time_zone(zone)
    { 'nombre' => @conversation.contact&.name.to_s, 'cita' => @record.summary.to_s,
      'fecha' => start.strftime(DATE_FORMATS.fetch(language)), 'hora' => start.strftime('%H:%M') }
  end

  def body_text
    if free_only?
      return Calendar::TemplateDefinitions.definition(:cancellation, language).fetch(:body) if @reason == 'cancellation'

      key = @reason == 'booking' ? 'customer_message' : 'customer_rescheduled_message'
      return I18n.t("integration_apps.calendars.#{key}", locale: language, title: '{{cita}}', start_at: '{{fecha}} {{hora}}')
    end

    body = Array(template['components']).find { |component| component['type'] == 'BODY' }
    body&.dig('text').presence || Calendar::TemplateDefinitions::DEFINITIONS.fetch(@template_name).fetch(language)[:body]
  end

  def rendered_body(values)
    components = Array(template&.fetch('components', []))
    header = components.find { |component| component['type'] == 'HEADER' }&.dig('text')
    footer = components.find { |component| component['type'] == 'FOOTER' }&.dig('text')
    [header, body_text, footer].compact.join("\n").gsub(/{{\s*([a-z0-9_]+)\s*}}/) do |placeholder|
      values.fetch(Regexp.last_match(1), placeholder)
    end
  end

  def template_params(values)
    { 'name' => template['name'], 'language' => template['language'], 'category' => template['category'],
      'namespace' => template['namespace'], 'content_mode' => 'rendered', 'processed_params' => { 'body' => values } }.compact
  end
end
