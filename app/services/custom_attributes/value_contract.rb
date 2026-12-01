class CustomAttributes::ValueContract
  JSON_TYPES = %w[number currency percent checkbox multi_list].freeze
  DATE_PATTERN = /\A\d{4}-\d{2}-\d{2}\z/
  DATETIME_PATTERN = /\A\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d+)?(?:Z|[+-]\d{2}:\d{2})\z/

  def self.validate!(definition, value)
    return if valid?(definition, value)

    raise ActionController::ParameterMissing, I18n.t('errors.custom_attribute_value.invalid',
                                                     key: definition.attribute_key, type: definition.attribute_display_type)
  end

  VALIDATORS = {
    'text' => :valid_text?, 'link' => :valid_link?, 'date' => :valid_date?, 'datetime' => :valid_datetime?,
    'number' => :valid_number?, 'currency' => :valid_number?, 'percent' => :valid_number?,
    'checkbox' => :valid_checkbox?, 'list' => :valid_list?, 'multi_list' => :valid_multi_list?
  }.freeze

  def self.valid?(definition, value)
    value.nil? || public_send(VALIDATORS.fetch(definition.attribute_display_type), value, definition)
  rescue ArgumentError
    false
  end

  def self.valid_number?(value, _definition)
    (value.is_a?(Integer) || value.is_a?(Float)) && value.finite?
  end

  def self.valid_checkbox?(value, _definition)
    [true, false].include?(value)
  end

  def self.valid_date?(value, _definition)
    value.is_a?(String) && DATE_PATTERN.match?(value) && Date.iso8601(value).iso8601 == value
  end

  def self.valid_text?(value, _definition)
    value.is_a?(String)
  end

  def self.valid_list?(value, definition)
    value.is_a?(String) && Array(definition.attribute_values).include?(value)
  end

  def self.valid_multi_list?(value, definition)
    value.is_a?(Array) && value.all? { |item| valid_list?(item, definition) }
  end

  # CSV cells and rendered automation templates encode typed values as JSON.
  # API JSON is validated without coercion.
  def self.decode(definition, value)
    return value unless value.is_a?(String) && JSON_TYPES.include?(definition.attribute_display_type)

    JSON.parse(value)
  rescue JSON::ParserError
    value
  end

  def self.valid_datetime?(value, _definition)
    value.is_a?(String) && DATETIME_PATTERN.match?(value) && valid_date?(value[0, 10], nil) && !!Time.iso8601(value)
  end

  def self.valid_link?(value, _definition)
    return false unless value.is_a?(String)

    uri = URI.parse(value)
    uri.is_a?(URI::HTTP) && uri.host.present?
  rescue URI::InvalidURIError
    false
  end
end
