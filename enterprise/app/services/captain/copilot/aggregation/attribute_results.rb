module Captain::Copilot::Aggregation::AttributeResults
  include Captain::Copilot::Aggregation::AttributeStatistics

  def calculate_attributes
    links = @attribute_fields.map(&:definition).select(&:link?).uniq(&:id)
    materialization = Captain::Copilot::Aggregation::AttributeLinks.new(@relation, links, @attribute_link_table)
    materialization.with_valid_links(method(:attribute_timeout!)) { calculate_attribute_results }
  end

  private

  def calculate_attribute_results
    attribute_timeout!
    groups = @attribute_groups.map(&:value_sql)
    rows = attribute_group_rows(groups)
    totals = groups.empty? ? rows.first : attribute_totals
    result = { measure: @attribute_measure, definition_id: @attribute.definition.id, unit: @fixed_unit,
               **extract_dimension_coverage(totals.symbolize_keys) }
    result.merge!(attribute_groups_result(rows, groups)) if groups.any?
    result
  end

  def attribute_group_rows(groups)
    columns = groups.each_with_index.map { |sql, index| "#{sql} AS dimension_#{index}" }
    grouped = @attribute_relation.unscope(:select, :order).select(*(columns + attribute_statistics))
    grouped = grouped.group(*groups.map { |sql| Arel.sql(sql) }).limit(Captain::Copilot::Aggregation::MAX_GROUPS + 1) if groups.any?

    rows = @model.connection.select_all(grouped.to_sql).to_a
    attribute_timeout!
    return rows unless rows.size > Captain::Copilot::Aggregation::MAX_GROUPS

    raise ArgumentError, 'More than 200 groups; narrow the filters. No partial totals were returned.'
  end

  def attribute_totals
    attribute_timeout!
    @model.connection.select_one(@attribute_relation.unscope(:select, :order).select(*attribute_statistics(include_value: false)).to_sql)
  end

  def attribute_groups_result(rows, groups)
    values = rows.map do |row|
      dimensions = groups.each_index.map { |index| row.delete("dimension_#{index}") }
      extract_dimension_coverage(row.symbolize_keys).merge(group: dimensions)
    end
    { groups: values, dimensions: @attribute_groups.map { |field| { definition_id: field.definition.id } },
      unit_definition_id: @unit_field&.definition&.id }
  end
end
