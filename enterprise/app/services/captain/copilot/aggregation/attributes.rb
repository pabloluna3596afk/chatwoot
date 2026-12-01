# Attribute analytics is a mode of Aggregation, never a source of individual records.
module Captain::Copilot::Aggregation::Attributes
  MAX_PREDICATES = 20
  HEAVY_ROWS = 10_000
  EXTRA_UNITS = 1
  TIMEOUT_SECONDS = 5
  ATTRIBUTE_MEASURES = %w[count count_present sum average minimum maximum].freeze

  def prepare_attribute_relation(relation, spec)
    @relation = relation
    prepare_attributes(spec)
  end

  def prepare_attributes(spec)
    spec = spec.deep_stringify_keys
    allowed = %w[measure attribute predicates group_by]
    raise ArgumentError, 'Unknown attribute aggregate options' if (spec.keys - allowed).any?
    raise ArgumentError, 'Unsupported attribute measure' unless ATTRIBUTE_MEASURES.include?(spec['measure'])

    @attribute = Captain::Copilot::Aggregation::AttributeField.new(@resource, spec.fetch('attribute'))
    @attribute_measure = spec.fetch('measure')
    if %w[count count_present].exclude?(@attribute_measure) && !@attribute.numeric?
      raise ArgumentError, 'This measure requires a numeric attribute'
    end
    groups = spec.fetch('group_by', [])
    raise ArgumentError, 'group_by must be an array of at most two attribute references' unless groups.is_a?(Array) && groups.size <= 2

    @attribute_groups = groups.map { |reference| Captain::Copilot::Aggregation::AttributeField.new(@resource, reference) }
    definition = @attribute.definition
    @fixed_unit = definition.analytics_unit
    if @fixed_unit.present? && definition.analytics_unit_attribute_id
      raise ArgumentError, 'Choose a fixed unit or a unit attribute, not both'
    end
    if definition.analytics_unit_attribute_id
      raise ArgumentError, 'A unit must reference another attribute' if definition.analytics_unit_attribute_id == definition.id

      @unit_field = Captain::Copilot::Aggregation::AttributeField.new(@resource, { definition_id: definition.analytics_unit_attribute_id })
      @attribute_groups << @unit_field unless @attribute_groups.any? { |field| field.definition.id == @unit_field.definition.id }
    end
    raise ArgumentError, 'Currency requires an explicit unit' if definition.currency? && @fixed_unit.blank? && !@unit_field
    raise ArgumentError, 'At most two dimensions, including the unit, are allowed' if @attribute_groups.size > 2

    predicates = spec.fetch('predicates', [])
    unless predicates.is_a?(Array) && predicates.size <= MAX_PREDICATES
      raise ArgumentError, 'predicates must be an array of at most 20 predicates'
    end
    @attribute_relation = predicates.reduce(@relation) { |relation, predicate| apply_attribute_predicate(relation, predicate) }
    self
  end

  def heavy_attributes?
    attribute_timeout!
    @attribute_groups.size == 2 || @relation.limit(HEAVY_ROWS + 1).pluck(@model.arel_table[:id]).size > HEAVY_ROWS
  end

  def attribute_query_summary
    { attribute: @attribute.definition.attribute_display_name, measure: @attribute_measure,
      dimensions: @attribute_groups.map { |field| field.definition.attribute_display_name }, unit: @fixed_unit }
  end

  # A single deadline covers the probe and each SQL statement. SET LOCAL is restored on success,
  # and the savepoint rolls it back on errors, even when the caller has an outer usage transaction.
  def with_attribute_timeout
    @model.transaction(requires_new: true) do
      connection = @model.connection
      previous = connection.select_value('SHOW statement_timeout')
      @attribute_deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + TIMEOUT_SECONDS
      attribute_timeout!
      result = yield
      connection.execute("SET LOCAL statement_timeout = #{connection.quote(previous)}")
      result
    end
  end

  def attribute_timeout!
    remaining = ((@attribute_deadline - Process.clock_gettime(Process::CLOCK_MONOTONIC)) * 1000).floor
    raise ArgumentError, 'Attribute analytics exceeded the five second deadline' unless remaining.positive?

    @model.connection.execute("SET LOCAL statement_timeout = #{remaining}")
  end

  def calculate_attributes
    attribute_timeout!
    groups = @attribute_groups.map(&:value_sql)
    columns = groups.each_with_index.map { |sql, index| "#{sql} AS dimension_#{index}" }
    grouped = @attribute_relation.unscope(:select, :order).select(*(columns + attribute_statistics))
    grouped = grouped.group(*groups.map { |sql| Arel.sql(sql) }).limit(Captain::Copilot::Aggregation::MAX_GROUPS + 1) if groups.any?
    rows = @model.connection.select_all(grouped.to_sql).to_a
    if rows.size > Captain::Copilot::Aggregation::MAX_GROUPS
      raise ArgumentError, 'More than 200 groups; narrow the filters. No partial totals were returned.'
    end

    totals = if groups.empty?
               rows.first
             else
               attribute_timeout!
               @model.connection.select_one(@attribute_relation.unscope(:select, :order).select(*attribute_statistics(include_value: false)).to_sql)
             end
    result = { measure: @attribute_measure, definition_id: @attribute.definition.id, unit: @fixed_unit, **totals.symbolize_keys }
    if groups.any?
      result[:groups] = rows.map do |row|
        dimensions = groups.each_index.map { |index| row.delete("dimension_#{index}") }
        row.symbolize_keys.merge(group: dimensions)
      end
      result[:dimensions] = @attribute_groups.map { |field| { definition_id: field.definition.id } }
      result[:unit_definition_id] = @unit_field&.definition&.id
    end
    result
  end

  private

  def apply_attribute_predicate(relation, predicate)
    unless predicate.is_a?(Hash) && (predicate.keys - %w[definition_id operator value]).empty? && predicate.key?('operator')
      raise ArgumentError, 'Each predicate requires definition_id, operator and a typed value (except present/missing)'
    end
    presence = %w[present missing].include?(predicate['operator'])
    raise ArgumentError, 'Unexpected or missing predicate value' if presence == predicate.key?('value')

    field = Captain::Copilot::Aggregation::AttributeField.new(@resource, predicate.slice('definition_id'))
    relation.where(field.predicate(predicate['operator'], predicate['value']))
  end

  def attribute_statistics(include_value: true)
    present = @attribute.present_sql
    valid = @attribute.valid_sql
    valid = "(#{valid} AND #{@unit_field.valid_sql})" if @unit_field
    stats = ['COUNT(*) AS matched_rows', "COUNT(*) FILTER (WHERE #{present}) AS present_rows",
             "COUNT(*) FILTER (WHERE #{valid}) AS valid_rows",
             "COUNT(*) FILTER (WHERE #{present} AND NOT COALESCE(#{valid}, FALSE)) AS invalid_rows",
             "COUNT(*) FILTER (WHERE NOT #{present}) AS missing_rows"]
    return stats unless include_value

    value = case @attribute_measure
            when 'count' then 'COUNT(*)'
            when 'count_present' then "COUNT(*) FILTER (WHERE #{valid})"
            else
              function = { 'sum' => 'SUM', 'average' => 'AVG', 'minimum' => 'MIN', 'maximum' => 'MAX' }.fetch(@attribute_measure)
              "(#{function}(#{@attribute.value_sql}) FILTER (WHERE #{valid}))::text"
            end
    stats + ["#{value} AS value"]
  end
end
