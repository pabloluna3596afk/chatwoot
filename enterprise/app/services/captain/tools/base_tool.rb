class Captain::Tools::BaseTool < RubyLLM::Tool
  attr_accessor :assistant, :copilot_tool_call_limiter

  def self.inherited(subclass)
    super
    subclass.prepend(Captain::Tools::Instrumentation)
  end

  def initialize(assistant, user: nil)
    @assistant = assistant
    @user = user
    super()
  end

  def parameters_schema
    schema = super
    return schema unless self.class.name.start_with?('Captain::Tools::Copilot::') ||
                         instance_of?(Captain::Tools::SearchDocumentationService)

    schema.merge('additionalProperties' => false)
  end

  def active?
    true
  end

  # Tools with **options must validate their declared schema before RubyLLM drops unknown arguments.
  def call(tool_call: nil, **arguments)
    signature = method(:execute)
    signature = signature.super_method while signature.owner == Captain::Tools::Instrumentation
    return super unless signature.parameters.any? { |kind, _| kind == :keyrest }

    errors = Captain::Copilot::SchemaErrors.messages(parameters_schema.to_h, arguments)
    return super if errors.empty?

    allowed = parameters_schema.to_h.stringify_keys.fetch('properties', {}).keys
    { error: "Invalid tool arguments: #{errors.join('; ')}. Arguments: #{allowed.join(', ')}" }
  end

  private

  def user_has_permission(permission)
    return false if @user.blank?

    account_user = AccountUser.find_by(account_id: @assistant.account_id, user_id: @user.id)
    return false if account_user.blank?

    return account_user.custom_role.permissions.include?(permission) if account_user.custom_role.present?

    account_user.administrator? || account_user.agent?
  end
end
