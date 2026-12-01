module Captain::Copilot::Aggregation::AttributeStatistics
  private

  def attribute_validity
    "#{@attribute.valid_sql} AND (#{dimension_validity})"
  end

  def dimension_validity
    dimensions = @attribute_groups.map { |field| "(NOT #{field.present_sql} OR COALESCE(#{field.valid_sql}, FALSE))" }
    dimensions << @unit_field.valid_sql if @unit_field
    dimensions.empty? ? 'TRUE' : dimensions.join(' AND ')
  end

  def coverage_statistics(field, prefix, valid: field.valid_sql)
    present = field.present_sql
    ["COUNT(*) FILTER (WHERE #{present}) AS #{prefix}present_rows",
     "COUNT(*) FILTER (WHERE #{valid}) AS #{prefix}valid_rows",
     "COUNT(*) FILTER (WHERE #{present} AND NOT COALESCE((#{valid}), FALSE)) AS #{prefix}invalid_rows",
     "COUNT(*) FILTER (WHERE NOT #{present}) AS #{prefix}missing_rows"]
  end

  def attribute_statistics(include_value: true)
    valid = attribute_validity
    stats = ['COUNT(*) AS matched_rows', *coverage_statistics(@attribute, '', valid: valid)]
    @attribute_groups.each_with_index { |field, index| stats.concat(coverage_statistics(field, "dimension_#{index}_")) }
    include_value ? stats + ["#{attribute_value(valid)} AS value"] : stats
  end

  def attribute_value(valid)
    return "COUNT(*) FILTER (WHERE #{dimension_validity})" if @attribute_measure == 'count'
    return "COUNT(*) FILTER (WHERE #{valid})" if @attribute_measure == 'count_present'

    function = { 'sum' => 'SUM', 'average' => 'AVG', 'minimum' => 'MIN', 'maximum' => 'MAX' }.fetch(@attribute_measure)
    "(#{function}(#{@attribute.value_sql}) FILTER (WHERE #{valid}))::text"
  end

  def extract_dimension_coverage(row)
    counters = %w[present valid invalid missing]
    row[:dimension_coverage] = @attribute_groups.each_with_index.map do |field, index|
      coverage = counters.to_h do |counter|
        key = "#{counter}_rows"
        [key.to_sym, row.delete("dimension_#{index}_#{key}".to_sym)]
      end
      coverage.merge(definition_id: field.definition.id)
    end
    row
  end
end
