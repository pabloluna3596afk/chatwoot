# Definition metadata only. All discovery entry points use the same eligibility and pagination contract.
class Captain::Copilot::AttributeSchema
  PAGE_SIZE = 50
  ORDERED_TYPES = %w[number currency percent date datetime].freeze

  def initialize(resource)
    @resource = resource
  end

  def page(cursor: nil)
    validate_cursor!(cursor)

    definitions = @resource.attribute_definitions.reject do |definition|
      Captain::Copilot::Resources::Columns.secret_key?(definition.attribute_key)
    end
    remaining = cursor ? definitions.select { |definition| definition.id > cursor } : definitions
    selected = remaining.first(PAGE_SIZE)
    has_more = remaining.size > PAGE_SIZE
    { custom_attributes: selected.map { |definition| schema(definition) }, total: definitions.size,
      has_more: has_more, next_cursor: (selected.last.id if has_more),
      aggregate_functions: Captain::Copilot::Aggregation::Attributes::ATTRIBUTE_MEASURES }
  end

  private

  def validate_cursor!(cursor)
    return if cursor.nil? || (cursor.is_a?(Integer) && cursor.positive?)

    raise ArgumentError, 'cursor must be a positive integer definition ID'
  end

  def schema(definition)
    type = definition.attribute_display_type
    ordered = ORDERED_TYPES.include?(type)
    numeric = Captain::Copilot::Aggregation::AttributeField::NUMERIC_TYPES.include?(type)
    { definition_id: definition.id, key: definition.attribute_key, name: definition.attribute_display_name, type: type,
      reference: { definition_id: definition.id }, values: (definition.attribute_values if type == 'list'),
      operators: %w[eq not_eq present missing] + (ordered ? %w[gt gte lt lte] : []),
      measures: numeric ? Captain::Copilot::Aggregation::Attributes::ATTRIBUTE_MEASURES : %w[count count_present],
      analytics_unit: definition.analytics_unit, analytics_unit_attribute_id: definition.analytics_unit_attribute_id }.compact
  end
end
