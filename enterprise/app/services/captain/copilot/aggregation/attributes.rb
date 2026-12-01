# Attribute analytics is a mode of Aggregation, never a source of individual records.
module Captain::Copilot::Aggregation::Attributes
  include Captain::Copilot::Aggregation::AttributePreparation
  include Captain::Copilot::Aggregation::AttributeResults

  MAX_PREDICATES = 20
  HEAVY_ROWS = 10_000
  EXTRA_UNITS = 1
  TIMEOUT_SECONDS = 5
  ATTRIBUTE_MEASURES = %w[count count_present sum average minimum maximum].freeze

  def prepare_attribute_relation(relation, spec)
    @relation = relation
    prepare_attributes(spec)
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
      attribute_timeout!
      connection.execute("SET LOCAL statement_timeout = #{connection.quote(previous)}")
      result
    end
  end

  def attribute_timeout!
    remaining = ((@attribute_deadline - Process.clock_gettime(Process::CLOCK_MONOTONIC)) * 1000).floor
    raise ArgumentError, 'Attribute analytics exceeded the five second deadline' unless remaining.positive?

    @model.connection.execute("SET LOCAL statement_timeout = #{remaining}")
  end
end
