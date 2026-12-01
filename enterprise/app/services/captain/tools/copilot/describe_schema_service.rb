class Captain::Tools::Copilot::DescribeSchemaService < Captain::Tools::BaseTool
  def self.name
    'describe_schema'
  end

  description 'Describe fields, custom attribute types and allowed analytical operations for a CRM resource'
  parameter :resource, type: :string, description: 'Resource kind: conversations or contacts', required: true

  parameter :cursor, type: :integer, description: 'Continue after next_cursor; pages contain 50 eligible definitions'

  def execute(resource:, cursor: nil)
    _model, permission = resource_access(resource)
    authorize_resource!(permission)
    resource = Captain::Copilot::Resources.build(resource, account: @assistant.account, user: @user)
    resource.describe(cursor: cursor)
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
end
