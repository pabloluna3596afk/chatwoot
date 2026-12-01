class Variables::ValueNormalizer
  def initialize(drops:)
    @drops = drops
  end

  def normalize(definition, raw_value)
    rendered = if raw_value.is_a?(Array)
                 raw_value.map { |item| render_custom_attribute_template(item) }
               else
                 render_custom_attribute_template(raw_value)
               end
    CustomAttributes::ValueContract.decode(definition, rendered)
  end

  private

  def render_custom_attribute_template(raw_value)
    return raw_value unless raw_value.is_a?(String) && (raw_value.include?('{{') || raw_value.include?('{%'))

    Variables::Resolver.new(drops: @drops).render(raw_value)
  end
end
