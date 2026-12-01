# Typed SQL expressions shared by attribute measures, predicates and dimensions.
# Keys are quoted as values, never interpolated as identifiers or SQL supplied by a model.
class Captain::Copilot::Aggregation::AttributeField
  NUMERIC_TYPES = %w[number currency percent].freeze
  DATETIME_PATTERN = '^[0-9]{4}-[0-9]{2}-[0-9]{2}T([01][0-9]|2[0-3]):[0-5][0-9]:[0-5][0-9](\.[0-9]+)?(Z|[+-](0[0-9]|1[0-5]):[0-5][0-9])$'.freeze
  attr_reader :definition

  def self.definitions(account, model)
    account.custom_attribute_definitions.where(ai_eligible: true, attribute_model: "#{model.model_name.singular}_attribute")
           .where.not(attribute_display_type: :multi_list).order(:id)
  end

  def initialize(resource, reference)
    unless reference.is_a?(Hash) && reference.stringify_keys.keys == ['definition_id'] &&
           reference.stringify_keys['definition_id'].is_a?(Integer)
      raise ArgumentError, 'Attribute references require an integer definition_id only'
    end

    @definition = resource.attribute_definitions.find(reference.stringify_keys.fetch('definition_id'))
    if Captain::Copilot::Resources::Columns.secret_key?(definition.attribute_key)
      raise ArgumentError, 'Sensitive attribute keys are unavailable to Copilot'
    end

    @connection = resource.class::MODEL.connection
    key = @connection.quote(definition.attribute_key)
    @json = "#{@connection.quote_table_name(resource.class::MODEL.table_name)}.custom_attributes -> #{key}"
    @text = "(#{@connection.quote_table_name(resource.class::MODEL.table_name)}.custom_attributes ->> #{key})"
  end

  def numeric?
    NUMERIC_TYPES.include?(definition.attribute_display_type)
  end

  def present_sql
    "(#{@text} IS NOT NULL AND #{@text} !~ '^[[:space:]]*$')"
  end

  def valid_sql
    "(#{present_sql} AND #{type_check})"
  end

  def value_sql
    cast = if numeric? then 'numeric'
           elsif definition.checkbox? then 'boolean'
           elsif definition.date? then 'date'
           elsif definition.datetime? then 'timestamptz'
           else
             'text'
           end
    "(CASE WHEN #{valid_sql} THEN #{@text}::#{cast} END)"
  end

  def predicate(operator, value)
    return present_sql if operator == 'present'
    return "NOT #{present_sql}" if operator == 'missing'

    operators = { 'eq' => '=', 'not_eq' => '<>', 'gt' => '>', 'gte' => '>=', 'lt' => '<', 'lte' => '<=' }
    sql_operator = operators[operator]
    raise ArgumentError, 'Unknown attribute predicate operator' unless sql_operator
    unless !value.nil? && CustomAttributes::ValueContract.valid?(definition, value)
      raise ArgumentError, "Invalid predicate value for definition #{definition.id}; dates need YYYY-MM-DD, datetimes need an explicit offset"
    end
    if definition.datetime? && !Regexp.new(DATETIME_PATTERN).match?(value)
      raise ArgumentError, 'Datetime predicate has an unsupported time or offset'
    end
    if %w[eq not_eq].exclude?(operator) && !(numeric? || definition.date? || definition.datetime?)
      raise ArgumentError, 'Ordered predicates require a numeric or date attribute'
    end

    "#{value_sql} #{sql_operator} #{@connection.quote(value)}"
  end

  private

  def type_check
    return "jsonb_typeof(#{@json}) = 'number'" if numeric?
    return "jsonb_typeof(#{@json}) = 'boolean'" if definition.checkbox?

    "jsonb_typeof(#{@json}) = 'string' AND #{string_check}"
  end

  def string_check
    case definition.attribute_display_type
    when 'date' then civil_date_check(@text)
    when 'datetime'
      "#{@text} ~ #{@connection.quote(DATETIME_PATTERN)} AND #{civil_date_check("left(#{@text}, 10)")}"
    when 'list'
      values = Array(definition.attribute_values).map { |value| @connection.quote(value) }
      values.empty? ? 'FALSE' : "#{@text} IN (#{values.join(', ')})"
    when 'link' then "#{@text} ~ '^https?://[^/[:space:]]+'"
    else 'TRUE'
    end
  end

  # PG14 has no pg_input_is_valid. CASE protects every cast, including malformed legacy dates.
  def civil_date_check(text)
    pattern = '^[0-9]{4}-(0[1-9]|1[0-2])-(0[1-9]|[12][0-9]|3[01])$'
    "(CASE WHEN #{text} ~ '#{pattern}' AND left(#{text}, 4) <> '0000' " \
      "THEN right(#{text}, 2)::integer <= EXTRACT(DAY FROM " \
      "(make_date(left(#{text}, 4)::integer, substring(#{text}, 6, 2)::integer, 1) + INTERVAL '1 month - 1 day')) ELSE FALSE END)"
  end
end
