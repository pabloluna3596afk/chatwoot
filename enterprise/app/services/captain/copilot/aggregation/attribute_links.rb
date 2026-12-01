# Materialize the write contract only after probing/approval, on the same SQL connection.
# A failed deadline or query rolls back the table with the analytics savepoint.
class Captain::Copilot::Aggregation::AttributeLinks
  BATCH_SIZE = 500

  def initialize(relation, definitions, table)
    @relation = relation
    @definitions = definitions
    @table = table
    @connection = relation.klass.connection
  end

  def with_valid_links(check_deadline)
    return yield if @definitions.empty?

    check_deadline.call
    @connection.execute("CREATE TEMPORARY TABLE #{@table} (record_id bigint, definition_id bigint, value text, " \
                        'PRIMARY KEY (record_id, definition_id)) ON COMMIT DROP')
    @relation.unscope(:select, :order).in_batches(of: BATCH_SIZE) do |batch|
      check_deadline.call
      rows = batch.pluck(:id, :custom_attributes).flat_map { |id, attributes| valid_values(id, attributes) }
      check_deadline.call
      insert_values(rows) if rows.any?
    end
    check_deadline.call
    result = yield
    check_deadline.call
    @connection.execute("DROP TABLE #{@table}")
    result
  end

  private

  def insert_values(rows)
    type = ActiveRecord::Type::String.new
    binds = rows.map { |row| ActiveRecord::Relation::QueryAttribute.new('value', row.last, type) }
    values = rows.each_with_index.map do |(id, definition_id, _value), index|
      "(#{@connection.quote(id)}, #{@connection.quote(definition_id)}, $#{index + 1})"
    end
    @connection.exec_query("INSERT INTO #{@table} (record_id, definition_id, value) VALUES #{values.join(', ')}",
                           'Copilot link materialization', binds)
  end

  def valid_values(id, attributes)
    @definitions.filter_map do |definition|
      value = attributes[definition.attribute_key]
      next unless value.is_a?(String) && CustomAttributes::ValueContract.valid?(definition, value)

      [id, definition.id, value]
    end
  end
end
