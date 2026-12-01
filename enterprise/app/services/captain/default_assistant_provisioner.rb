class Captain::DefaultAssistantProvisioner
  ELIGIBLE_KEY = 'default_captain_assistant_eligible'.freeze
  COMPLETED_KEY = 'default_captain_assistant_completed'.freeze

  def initialize(account:)
    @account = account
  end

  def perform(include_existing: false, dry_run: false)
    account.with_lock do
      result = outcome(include_existing)
      return result if dry_run || %i[created already_visible].exclude?(result)

      if result == :created
        assistant = create_assistant
        if account.custom_attributes['onboarding_version'] == 2 && account.custom_attributes['onboarding_assistant_id'].nil?
          account.custom_attributes['onboarding_assistant_id'] = assistant.id
        end
      end
      account.update!(settings: account.settings.merge(COMPLETED_KEY => true))
      result
    end
  end

  private

  attr_reader :account

  def outcome(include_existing)
    return :completed if account.settings[COMPLETED_KEY] == true
    return :existing_account unless include_existing || account.settings[ELIGIBLE_KEY] == true
    return :ineligible unless account.feature_enabled?('captain_integration')
    return :already_visible if account.captain_assistants.exists?

    return :limit_reached if visible_capacity_exhausted?

    :created
  end

  def visible_capacity_exhausted?
    limit = account.plan_limit(:max_captain_assistants) if account.plan.present?
    limit && limit <= 0
  end

  def create_assistant
    account.captain_assistants.create!(
      name: "#{Captain::Assistant::DEFAULT_NAME_PREFIX}#{account.name}",
      description: "Asistente de #{account.name}. Ayuda al equipo con sus consultas.".truncate(Captain::Assistant::DESCRIPTION_LENGTH_LIMIT),
      config: { 'product_name' => account.name, 'feature_faq' => false, 'feature_memory' => false, 'feature_citation' => false }
    )
  end
end
