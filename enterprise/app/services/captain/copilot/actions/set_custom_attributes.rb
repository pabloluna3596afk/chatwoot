class Captain::Copilot::Actions::SetCustomAttributes < Captain::Copilot::Actions::BaseAction
  NAME = 'set_custom_attributes'.freeze
  RESOURCE = 'conversations'.freeze
  ATTRIBUTE_MODEL = 'conversation_attribute'.freeze
  DESCRIPTION = 'Set custom attributes on each conversation. Arguments: attributes, an object from account-defined keys to ' \
                'strictly typed values (arrays for multi_list). Managed and sensitive attributes cannot be written.'.freeze
  ARGUMENTS = {
    type: 'object', additionalProperties: false, required: %w[attributes],
    properties: {
      attributes: { type: 'object', minProperties: 1, maxProperties: 10,
                    additionalProperties: { type: %w[string number boolean array], items: { type: 'string' }, uniqueItems: true } }
    }
  }.deep_stringify_keys.freeze

  # The same write as the dashboard's attributes panel, which keeps the other attributes.
  def perform(record)
    merged = Variables::Writer.new(account: @account).patch(
      scope: self.class::ATTRIBUTE_MODEL.delete_suffix('_attribute'), current: record.custom_attributes, values: attributes
    )
    return :skipped if merged == record.custom_attributes

    record.update!(custom_attributes: merged)
    :applied
  end

  def card(_ids)
    super.merge(values: { attributes: attributes.map { |key, value| "#{key}: #{value}" }.join(', ') })
  end

  private

  def attributes
    @arguments['attributes']
  end

  def validate!
    definitions = @account.custom_attribute_definitions.where(attribute_model: self.class::ATTRIBUTE_MODEL).index_by(&:attribute_key)
    unknown = attributes.keys - definitions.keys
    raise ArgumentError, "Unknown attributes: #{unknown.join(', ')}" if unknown.any?

    attributes.each { |key, value| validate_attribute!(definitions.fetch(key), value) }
  end

  def validate_attribute!(definition, value)
    key = definition.attribute_key
    protected_key = Captain::Copilot::Resources::Columns.secret_key?(key) ||
                    [Flows::StateSyncService::ATTR_ESTADO, Flows::StateSyncService::ATTR_LABEL, Flows::StateSyncService::ATTR_UPDATED].include?(key)
    raise ArgumentError, "Read-only attribute: #{key}" if protected_key || Variables::Ownership.for(definition)

    schema = value_schema(definition)
    schema[:allOf] = [{ pattern: definition.regex_pattern }] if definition.regex_pattern.present? && schema[:type] == 'string'
    return if JSONSchemer.schema(schema.deep_stringify_keys).valid?(value)

    raise ArgumentError, "Invalid #{definition.attribute_display_type} value for #{key}"
  end

  VALUE_SCHEMAS = {
    'text' => { type: 'string' },
    'number' => { type: 'number' }, 'currency' => { type: 'number' }, 'percent' => { type: 'number' },
    'checkbox' => { type: 'boolean' },
    'date' => { type: 'string', format: 'date' }, 'datetime' => { type: 'string', format: 'date-time' },
    'link' => { type: 'string', format: 'uri', pattern: '^https?://' }
  }.freeze

  def value_schema(definition)
    type = definition.attribute_display_type
    return VALUE_SCHEMAS.fetch(type).dup if VALUE_SCHEMAS.key?(type)
    return { type: 'string', enum: definition.attribute_values } if type == 'list'
    return { type: 'array', uniqueItems: true, items: { type: 'string', enum: definition.attribute_values } } if type == 'multi_list'

    raise ArgumentError, "Unsupported attribute type: #{type}"
  end
end
