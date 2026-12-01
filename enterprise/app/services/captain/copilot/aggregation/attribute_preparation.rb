module Captain::Copilot::Aggregation::AttributePreparation
  def prepare_attributes(spec)
    @attribute_fields = []
    @attribute_link_table = @model.connection.quote_table_name("copilot_links_#{SecureRandom.hex(12)}")
    spec = spec.deep_stringify_keys
    validate_attribute_options!(spec)
    @attribute = attribute_field(spec.fetch('attribute'))
    @attribute_measure = spec.fetch('measure')
    raise ArgumentError, 'This measure requires a numeric attribute' if %w[count count_present].exclude?(@attribute_measure) && !@attribute.numeric?

    prepare_dimensions(spec.fetch('group_by', []))
    prepare_units
    prepare_predicates(spec.fetch('predicates', []))
    self
  end

  private

  def attribute_field(reference)
    field = Captain::Copilot::Aggregation::AttributeField.new(@resource, reference, link_table: @attribute_link_table)
    @attribute_fields << field
    field
  end

  def validate_attribute_options!(spec)
    raise ArgumentError, 'Unknown attribute aggregate options' if (spec.keys - %w[measure attribute predicates group_by]).any?

    return if Captain::Copilot::Aggregation::Attributes::ATTRIBUTE_MEASURES.include?(spec['measure'])

    raise ArgumentError, 'Unsupported attribute measure'
  end

  def prepare_dimensions(groups)
    raise ArgumentError, 'group_by must be an array of at most two attribute references' unless groups.is_a?(Array) && groups.size <= 2

    @attribute_groups = groups.map { |reference| attribute_field(reference) }
  end

  def prepare_units
    definition = @attribute.definition
    @fixed_unit = definition.analytics_unit
    @unit_field = nil
    raise ArgumentError, 'Choose a fixed unit or a unit attribute, not both' if @fixed_unit.present? && definition.analytics_unit_attribute_id

    add_unit_dimension(definition) if definition.analytics_unit_attribute_id
    validate_currency_unit!
    raise ArgumentError, 'At most two dimensions, including the unit, are allowed' if @attribute_groups.size > 2
  end

  def validate_currency_unit!
    return unless @attribute.definition.currency? && @fixed_unit.blank? && !@unit_field

    raise ArgumentError, 'Currency requires an explicit unit'
  end

  def add_unit_dimension(definition)
    raise ArgumentError, 'A unit must reference another attribute' if definition.analytics_unit_attribute_id == definition.id

    @unit_field = attribute_field({ definition_id: definition.analytics_unit_attribute_id })
    @attribute_groups << @unit_field unless @attribute_groups.any? { |field| field.definition.id == @unit_field.definition.id }
  end

  def prepare_predicates(predicates)
    unless predicates.is_a?(Array) && predicates.size <= Captain::Copilot::Aggregation::Attributes::MAX_PREDICATES
      raise ArgumentError, 'predicates must be an array of at most 20 predicates'
    end

    @attribute_relation = predicates.reduce(@relation) { |relation, predicate| apply_attribute_predicate(relation, predicate) }
  end

  def apply_attribute_predicate(relation, predicate)
    unless predicate.is_a?(Hash) && (predicate.keys - %w[definition_id operator value]).empty? && predicate.key?('operator')
      raise ArgumentError, 'Each predicate requires definition_id, operator and a typed value (except present/missing)'
    end

    presence = %w[present missing].include?(predicate['operator'])
    raise ArgumentError, 'Unexpected or missing predicate value' if presence == predicate.key?('value')

    field = attribute_field(predicate.slice('definition_id'))
    relation.where(field.predicate(predicate['operator'], predicate['value']))
  end
end
