# Typed SQL expressions shared by attribute measures, predicates and dimensions.
# Keys are quoted as values, never interpolated as identifiers or SQL supplied by a model.
class Captain::Copilot::Aggregation::AttributeField
  NUMERIC_TYPES = %w[number currency percent].freeze
  DATETIME_PATTERN = '^[0-9]{4}-[0-9]{2}-[0-9]{2}T([01][0-9]|2[0-3]):[0-5][0-9]:[0-5][0-9](\.[0-9]+)?(Z|[+-](0[0-9]|1[0-5]):[0-5][0-9])$'.freeze
  OPERATORS = { 'eq' => '=', 'not_eq' => '<>', 'gt' => '>', 'gte' => '>=', 'lt' => '<', 'lte' => '<=' }.freeze
  attr_reader :definition

  def self.definitions(account, model)
    account.custom_attribute_definitions.where(ai_eligible: true, attribute_model: "#{model.model_name.singular}_attribute")
           .where.not(attribute_display_type: :multi_list).order(:id)
  end

  def initialize(resource, reference, link_table:)
    @definition = resource.attribute_definitions.find(reference_id(reference))
    validate_definition!
    @link_table = link_table
    @record_id = "#{resource.class::MODEL.quoted_table_name}.id"
    @connection = resource.class::MODEL.connection
    key = @connection.quote(definition.attribute_key)
    column = "#{@connection.quote_table_name(resource.class::MODEL.table_name)}.custom_attributes"
    @json = "#{column} -> #{key}"
    @text = "(#{column} ->> #{key})"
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
    "(CASE WHEN #{valid_sql} THEN #{@text}::#{sql_type} END)"
  end

  def predicate(operator, value)
    return present_sql if operator == 'present'
    return "NOT #{present_sql}" if operator == 'missing'

    sql_operator = OPERATORS.fetch(operator) { raise ArgumentError, 'Unknown attribute predicate operator' }
    validate_predicate!(operator, value)
    "#{value_sql} #{sql_operator} #{@connection.quote(value)}"
  end

  private

  def reference_id(reference)
    unless reference.is_a?(Hash) && reference.stringify_keys.keys == ['definition_id'] && reference.stringify_keys['definition_id'].is_a?(Integer)
      raise ArgumentError, 'Attribute references require an integer definition_id only'
    end

    reference.stringify_keys.fetch('definition_id')
  end

  def validate_definition!
    if Captain::Copilot::Resources::Columns.secret_key?(definition.attribute_key)
      raise ArgumentError, 'Sensitive attribute keys are unavailable to Copilot'
    end
  end

  def sql_type
    return 'numeric' if numeric?

    { 'checkbox' => 'boolean', 'date' => 'date', 'datetime' => 'timestamptz' }.fetch(definition.attribute_display_type, 'text')
  end

  def validate_predicate!(operator, value)
    unless !value.nil? && CustomAttributes::ValueContract.valid?(definition, value)
      raise ArgumentError, "Invalid predicate value for definition #{definition.id}; dates need YYYY-MM-DD, datetimes need an explicit offset"
    end

    validate_datetime_predicate!(value) if definition.datetime?
    validate_ordered_predicate!(operator)
  end

  def validate_ordered_predicate!(operator)
    return if %w[eq not_eq].include?(operator) || numeric? || definition.date? || definition.datetime?

    raise ArgumentError, 'Ordered predicates require a numeric or date attribute'
  end

  def validate_datetime_predicate!(value)
    return if Regexp.new(DATETIME_PATTERN).match?(value)

    raise ArgumentError, 'Datetime predicate has an unsupported time or offset'
  end

  def type_check
    return "jsonb_typeof(#{@json}) = 'number'" if numeric?
    return "jsonb_typeof(#{@json}) = 'boolean'" if definition.checkbox?

    "jsonb_typeof(#{@json}) = 'string' AND #{string_check}"
  end

  def string_check
    case definition.attribute_display_type
    when 'link'
      "EXISTS (SELECT 1 FROM #{@link_table} AS valid_link WHERE valid_link.record_id = #{@record_id} " \
        "AND valid_link.definition_id = #{definition.id} AND valid_link.value = #{@text})"
    when 'date' then civil_date_check(@text)
    when 'datetime'
      "#{@text} ~ #{@connection.quote(DATETIME_PATTERN)} AND #{civil_date_check("left(#{@text}, 10)")}"
    when 'list'
      values = Array(definition.attribute_values).map { |value| @connection.quote(value) }
      values.empty? ? 'FALSE' : "#{@text} IN (#{values.join(', ')})"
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
