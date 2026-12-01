module Enterprise::Concerns::Account
  extend ActiveSupport::Concern

  included do
    store_accessor :settings, :conversation_required_attributes

    before_create :mark_default_captain_assistant_eligible
    after_update_commit :provision_default_captain_assistant_after_features

    has_many :sla_policies, dependent: :destroy_async
    has_many :applied_slas, dependent: :destroy_async
    has_many :custom_roles, dependent: :destroy_async
    has_many :agent_capacity_policies, dependent: :destroy_async

    has_many :captain_assistants, -> { customer_visible }, dependent: :destroy_async, class_name: 'Captain::Assistant', inverse_of: :account
    has_many :internal_captain_assistants, -> { internal }, dependent: :destroy_async, class_name: 'Captain::Assistant', inverse_of: :account
    has_many :captain_assistant_responses, dependent: :destroy_async, class_name: 'Captain::AssistantResponse'
    has_many :captain_faq_observations, dependent: :destroy_async, class_name: 'Captain::FaqObservation'
    has_many :captain_faq_suggestions, dependent: :destroy_async, class_name: 'Captain::FaqSuggestion'
    has_many :captain_documents, dependent: :destroy_async, class_name: 'Captain::Document'
    has_many :captain_custom_tools, dependent: :destroy_async, class_name: 'Captain::CustomTool'
    has_many :captain_decisions, dependent: :delete_all, class_name: 'Captain::Decision'
    has_many :captain_agent_sessions, dependent: :destroy_async, class_name: 'Captain::AgentSession'
    has_many :conversation_outcomes, dependent: :destroy_async

    has_many :copilot_threads, dependent: :destroy_async
    has_many :companies, dependent: :destroy_async
    has_many :calls, dependent: :destroy_async

    has_one :saml_settings, dependent: :destroy_async, class_name: 'AccountSamlSettings'
  end

  private

  def sync_plan_features
    super
    provision_default_captain_assistant
  end

  def mark_default_captain_assistant_eligible
    self.settings = settings.merge(Captain::DefaultAssistantProvisioner::ELIGIBLE_KEY => true)
  end

  def provision_default_captain_assistant_after_features
    return if saved_change_to_plan_id?
    return unless Featurable::FEATURE_FLAG_COLUMNS.any? { |column| saved_change_to_attribute?(column) }

    provision_default_captain_assistant
  end

  def provision_default_captain_assistant
    # A separate instance preserves saved_changes for the remaining account callbacks.
    provisioned_account = Account.find(id)
    Captain::DefaultAssistantProvisioner.new(account: provisioned_account).perform
    # Keep subsequent settings writes on this instance from erasing the internal markers.
    self.settings = provisioned_account.settings
    self.custom_attributes = provisioned_account.custom_attributes
    clear_attribute_changes(%w[settings custom_attributes])
  end
end
