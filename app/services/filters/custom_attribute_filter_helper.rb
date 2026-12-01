module Filters::CustomAttributeFilterHelper
  NUMERIC_FILTER_OPERATORS = %w[equal_to not_equal_to is_present is_not_present is_greater_than is_less_than].freeze

  def custom_attribute_query(query_hash, custom_attribute_type, current_index)
    @attribute_key = query_hash[:attribute_key]
    @custom_attribute_type = custom_attribute_type
    attribute_data_type
    return '' if @custom_attribute.blank?

    build_custom_attr_query(query_hash, current_index)
  end

  private

  def attribute_model
    @attribute_model = @custom_attribute_type.presence || self.class::ATTRIBUTE_MODEL
  end

  def attribute_data_type
    attribute_type = custom_attribute(@attribute_key, @account, attribute_model).try(:attribute_display_type)
    @attribute_data_type = self.class::ATTRIBUTE_TYPES[attribute_type]
  end

  def build_custom_attr_query(query_hash, current_index)
    table_name = attribute_model == 'conversation_attribute' ? 'conversations' : 'contacts'
    return multi_list_query(table_name, query_hash, current_index) if @attribute_data_type == 'jsonb'

    validate_custom_attribute_values!(query_hash)
    validate_numeric_filter_operator!(query_hash[:filter_operator])
    filter_operator_value = filter_operation(query_hash, current_index)
    query_operator = query_hash[:query_operator]

    expression = if attribute_data_type == 'text'
                   "LOWER(#{table_name}.custom_attributes ->> ?)::text"
                 else
                   "(#{table_name}.custom_attributes ->> ?)::#{attribute_data_type}"
                 end
    predicate = "#{expression} #{filter_operator_value}"
    predicate = "(#{predicate} OR #{expression} IS NULL)" if query_hash[:filter_operator] == 'not_equal_to'
    keys = query_hash[:filter_operator] == 'not_equal_to' ? [@attribute_key, @attribute_key] : [@attribute_key]
    ActiveRecord::Base.sanitize_sql_array(["#{predicate} #{query_operator} ", *keys])
  end

  # Equality requires all selected options; contains matches any selected option.
  # Treat legacy scalars/nulls as absent, without changing stored values.
  def multi_list_query(table_name, query_hash, current_index)
    expression = ActiveRecord::Base.sanitize_sql_array(["#{table_name}.custom_attributes -> ?", @attribute_key])
    array = "CASE WHEN jsonb_typeof(#{expression}) = 'array' THEN #{expression} ELSE '[]'::jsonb END"
    placeholder = "value_#{current_index}"
    @filter_values[placeholder] = Array(query_hash[:values]).map(&:to_s)
    predicate = multi_list_predicate(array, query_hash[:filter_operator], placeholder)
    "(#{predicate}) #{query_hash[:query_operator]} "
  end

  def multi_list_predicate(array, operator, placeholder)
    any = "jsonb_exists_any(#{array}, ARRAY[:#{placeholder}]::text[])"
    all = "jsonb_exists_all(#{array}, ARRAY[:#{placeholder}]::text[])"
    case operator
    when 'equal_to' then all
    when 'not_equal_to' then "NOT (#{all})"
    when 'contains' then any
    when 'does_not_contain', 'not_contains' then "NOT (#{any})"
    when 'is_present' then "jsonb_array_length(#{array}) > 0"
    when 'is_not_present' then "jsonb_array_length(#{array}) = 0"
    else
      raise CustomExceptions::CustomFilter::InvalidOperator.new(attribute_name: @attribute_key,
                                                                allowed_keys: %w[equal_to not_equal_to contains does_not_contain is_present
                                                                                 is_not_present])
    end
  end

  def validate_numeric_filter_operator!(filter_operator)
    return unless @attribute_data_type == 'numeric'
    return if NUMERIC_FILTER_OPERATORS.include?(filter_operator)

    raise CustomExceptions::CustomFilter::InvalidOperator.new(attribute_name: @attribute_key, allowed_keys: NUMERIC_FILTER_OPERATORS)
  end

  def validate_custom_attribute_values!(query_hash)
    return unless @attribute_data_type.in?(%w[date numeric])
    return if query_hash[:filter_operator].in?(%w[is_present is_not_present])
    return if @attribute_data_type == 'date' && query_hash[:filter_operator] == 'days_before'

    Array(query_hash[:values]).each do |value|
      coerce_lt_gt_value(value, @attribute_data_type, @attribute_key)
    end
  end

  def custom_attribute(attribute_key, account, custom_attribute_type)
    current_account = account || Current.account
    attribute_model = custom_attribute_type.presence || self.class::ATTRIBUTE_MODEL
    @custom_attribute = current_account.custom_attribute_definitions.where(
      attribute_model: attribute_model
    ).find_by(attribute_key: attribute_key)
  end
end
