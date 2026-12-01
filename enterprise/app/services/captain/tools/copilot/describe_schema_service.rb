class Captain::Tools::Copilot::DescribeSchemaService < Captain::Tools::BaseTool
  def self.name
    'describe_schema'
  end

  description 'Describe fields, custom attribute types and allowed analytical operations for a CRM resource'
  parameter :resource, type: :string, description: 'Resource kind: conversations or contacts', required: true

  def execute(resource:)
    _model, permission = resource_access(resource)
    authorize_resource!(permission)
    resource = Captain::Copilot::Resources.build(resource, account: @assistant.account, user: @user)
    definitions = resource.attribute_definitions
    definitions = definitions.reject { |definition| Captain::Copilot::Resources::Columns.secret_key?(definition.attribute_key) }

    resource.describe.merge(custom_attributes: definitions.map { |definition| attribute_schema(definition) },
                            aggregate_functions: Captain::Copilot::Aggregation::Attributes::ATTRIBUTE_MEASURES)
  rescue ArgumentError => e
    { error: e.message }
  end

  def active?
    user_has_permission('conversation_manage') || user_has_permission('conversation_unassigned_manage') ||
      user_has_permission('conversation_participating_manage') || user_has_permission('contact_manage')
  end

  private

  def resource_access(resource)
    case resource
    when 'conversations' then %w[conversation_attribute conversation]
    when 'contacts' then %w[contact_attribute contact]
    else raise ArgumentError, 'resource must be conversations or contacts'
    end
  end

  def authorize_resource!(permission)
    allowed = if permission == 'contact'
                user_has_permission('contact_manage')
              else
                %w[conversation_manage conversation_unassigned_manage conversation_participating_manage].any? do |name|
                  user_has_permission(name)
                end
              end
    raise ArgumentError, "You do not have permission to view #{permission}s" unless allowed
  end

  def attribute_schema(definition)
    type = definition.attribute_display_type
    { definition_id: definition.id, key: definition.attribute_key, name: definition.attribute_display_name, type: type,
      values: (%w[list multi_list].include?(type) ? definition.attribute_values : nil),
      reference: { definition_id: definition.id }, analytics_unit: definition.analytics_unit,
      analytics_unit_attribute_id: definition.analytics_unit_attribute_id }.compact
  end
end
