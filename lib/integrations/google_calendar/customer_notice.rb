class Integrations::GoogleCalendar::CustomerNotice
  DATE_FORMATS = { 'es' => '%d/%m/%Y', 'en' => '%m/%d/%Y' }.freeze
  TEMPLATE_COMPONENTS = %w[BODY BUTTONS].freeze

  def initialize(conversation:, record:, timezone:, **options)
    options.assert_valid_keys(:sender, :template_name, :reason, :in_chat)
    template_name = options.fetch(:template_name, Calendar::ActivationKit::TEMPLATE_NAME)
    @in_chat = options.fetch(:in_chat, false)
    @reason = options[:reason]&.to_s || Calendar::TemplateDefinitions::FUNCTIONS.key(template_name)
    @template_name = Calendar::TemplateDefinitions::FUNCTIONS.fetch(@reason, template_name)
    @conversation = conversation
    @sender = options[:sender]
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

  # Conversation's messaging-window check uses a strict timestamp comparison for WhatsApp.
  def self.window_open?(conversation)
    conversation.can_reply?
  end

  def chat_text
    rendered_body(body_values)
  end

  def available? = template.present? || free_preview_available?

  def preview_template
    return unless whatsapp_cloud? && preview_source

    preview_content
  end

  # The actual delivery source also remains readable when its channel or window cannot send.
  def preview_content
    selected = template || canonical_template
    selected.merge('components' => preview_components(selected))
  end

  def deliver!(additional_attributes: {})
    return false unless deliverable?

    @record.with_lock do
      free = self.class.window_open?(@conversation)
      next false if free_only? && !free

      next false if !free && template.nil?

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

  def deliverable?
    whatsapp_cloud? && (template || free_preview_available?)
  end

  # Reminder identity includes the scheduled start and attempt claim; moves and released claims may be reminded again.
  def notice_identity(additional_attributes)
    identity = { 'reason' => @reason }
    identity.merge!(additional_attributes.fetch('customer_reminder')) if additional_attributes['customer_reminder']
    identity['revision'] = reschedule_revision if @reason == 'reschedule'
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
    attributes = { 'calendar_template_resource' => snapshot }
    attributes['items'] = preview_items if free && snapshot.fetch('actions').any?
    message = @conversation.messages.new(
      account_id: @conversation.account_id, inbox_id: @conversation.inbox_id, message_type: :outgoing, sender: @sender,
      content: rendered_body(values), content_type: attributes['items'] ? :input_select : :text,
      content_attributes: attributes,
      additional_attributes: message_metadata(additional_attributes, identity, values, free)
    )
    message.variables_resolved!
    message.save!
  end

  def preview_items
    Calendar::TemplateDefinitions.button_labels(template, @reason, language).map { |label| { 'value' => label, 'title' => label } }
  end

  def message_metadata(additional_attributes, identity, values, free)
    metadata = additional_attributes.merge('calendar_event_id' => @record.id, 'calendar_notice' => identity)
    metadata['calendar_notice_template'] = template_params(values) if template && !free_only?
    metadata['template_params'] = template_params(values) unless free
    metadata
  end

  def preview_source
    template || (free_preview_available? ? canonical_template : nil)
  end

  def preview_components(selected)
    components = Array(selected.fetch('components', [])).reject { |item| TEMPLATE_COMPONENTS.include?(item['type']) }
    components << { 'type' => 'BODY', 'text' => body_text }
    buttons = Calendar::TemplateDefinitions.button_labels(selected, @reason, language)
    components << { 'type' => 'BUTTONS', 'buttons' => buttons.map { |text| { 'type' => 'QUICK_REPLY', 'text' => text } } }
    components
  end

  def free_only?
    @in_chat || %w[booking reschedule].include?(@reason)
  end

  def free_preview_available?
    return true if free_only?
    return false unless self.class.window_open?(@conversation)

    !resources.resource&.status_incompatible?
  end

  def snapshot
    selected = template || (free_preview_available? ? canonical_template : nil)
    return resources.message_snapshot(selected) if selected && !free_only?

    { 'function' => @reason, 'language' => language, 'actions' => {} }
  end

  def resources
    @resources ||= Calendar::TemplateResources.new(
      account: @conversation.account, function: Calendar::TemplateDefinitions::FUNCTIONS.key(@template_name),
      language: language, channel: channel
    )
  end

  def channel
    @conversation.inbox&.channel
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
    return Calendar::TemplateDefinitions.free_form_body(@reason, language) if free_only?

    selected = template || canonical_template
    body = Array(selected['components']).find { |component| component['type'] == 'BODY' }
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
    {
      'name' => template['name'], 'language' => template['language'], 'category' => template['category'],
      'namespace' => template['namespace'], 'content_mode' => 'rendered',
      'processed_params' => { 'body' => values }
    }.compact
  end

  def canonical_template
    definition = if Calendar::TemplateDefinitions::FUNCTIONS.key?(@reason)
                   Calendar::TemplateDefinitions.definition(@reason, language)
                 else
                   { body: body_text, buttons: [] }
                 end
    {
      'name' => @template_name, 'language' => language,
      'components' => [
        { 'type' => 'BODY', 'text' => definition.fetch(:body) },
        { 'type' => 'BUTTONS', 'buttons' => definition.fetch(:buttons).map { |label| { 'type' => 'QUICK_REPLY', 'text' => label } } }
      ]
    }
  end

  def reschedule_revision
    @record.activities.where("details ? 'start_at'").where(action: %w[updated moved_in_google]).order(:id).last&.id || @record.updated_at.to_f
  end
end
