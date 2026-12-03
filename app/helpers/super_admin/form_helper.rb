module SuperAdmin::FormHelper
  SECTION_ATTRIBUTES = {
    limits: %i[limits limit_values responses_consumed copilot_responses_consumed internal_calls_consumed
               customer_responses_consumed documents_consumed limit_responses limit_copilot_responses limit_internal_calls limit_documents],
    features: %i[feature_keys all_features manually_managed_features],
    models: %i[captain_models],
    pricing: %i[price_monthly price_yearly addon_agent_price addon_bot_price addon_inbox_price addon_storage_100mb_price
                addon_storage_250mb_price credit_unit_price],
    branding: %i[web_widget_branding],
    access: %i[password confirmed_at type]
  }.freeze
  ATTRIBUTE_SECTIONS = SECTION_ATTRIBUTES.each_with_object({}) do |(section, attributes), lookup|
    attributes.each { |attribute| lookup[attribute] = section }
  end.freeze
  WIDE_FIELDS = %w[Text RichText SerializedField ActiveStorage HasMany AccountLimitsField AccountFeaturesField
                   ManuallyManagedFeaturesField CaptainModelOverridesField PlanLimitsField PlanFeaturesField WebWidgetBrandingField].freeze

  def form_sections(page)
    sections = page.attributes(controller.action_name).flat_map do |title, attributes|
      if title.present?
        [[title, attributes]]
      else
        attributes.group_by { |field| ATTRIBUTE_SECTIONS.fetch(field.attribute.to_sym, :general) }.to_a
      end
    end
    sections.map.with_index do |(title, attributes), index|
      { key: "form-#{index}", label: t("super_admin.forms.sections.#{title}", default: title.to_s.humanize), fields: attributes }
    end
  end

  def wide_form_field?(field)
    WIDE_FIELDS.include?(field.class.name.demodulize)
  end

  def active_form_section(sections, resource)
    sections.find { |section| section[:fields].any? { |field| resource.errors[field.attribute].any? } }&.fetch(:key) || active_tab(sections)
  end
end
