require 'rails_helper'

RSpec.describe Captain::DefaultAssistantProvisioner do
  subject(:service) { described_class.new(account: account) }

  let(:account) { create(:account, name: 'Mi Tienda') }
  let(:plan) { Plan.create!(name: 'Captain', slug: 'captain-default', feature_keys: ['captain_integration'], max_captain_assistants: 1) }

  it 'preserves the maximum account name on creation and later activation without a shorter SQL limit' do
    name = 'a' * ApplicationRecord::MAX_STRING_COLUMN_LENGTH
    fresh = create(:account, name: name, plan: plan)
    delayed = create(:account, name: name)
    delayed.enable_features!('captain_integration')

    [fresh, delayed].each do |record|
      expect(record.captain_assistants.sole.name).to eq("#{Captain::Assistant::DEFAULT_NAME_PREFIX}#{name}")
    end
    expect(Captain::Assistant.columns_hash.fetch('name').limit).to be_nil
  end

  it 'preserves plan-period and other feature callbacks while provisioning' do
    previous_plan = Plan.create!(name: 'Before', slug: 'before-captain', feature_keys: ['automations'])
    account.update!(plan: previous_plan)
    previous_usage = account.current_usage_period
    account.enable_features!('conversation_unread_counts')
    expect(account).to receive(:clear_unread_conversation_counts_cache).and_call_original

    travel_to(1.hour.from_now) do
      account.update!(plan: plan, feature_conversation_unread_counts: false)
      expect(previous_usage.reload.closed_at).to eq(Time.current)
      expect(account.reload.current_usage_period.id).not_to eq(previous_usage.id)
      expect(account.captain_assistants.count).to eq(1)
      expect(account).not_to be_feature_conversation_unread_counts
    end
  end

  it 'marks new accounts and provisions after plan feature sync with normal onboarding defaults' do
    account.update!(plan: plan)

    assistant = account.captain_assistants.sole
    expect(account.reload.settings).to include(described_class::ELIGIBLE_KEY => true,
                                               described_class::COMPLETED_KEY => true)
    expect(assistant).to have_attributes(name: 'Asistente de Mi Tienda', product_name: 'Mi Tienda', internal?: false)
    expect(assistant.description).to include('Mi Tienda')
    expect(assistant.config).to include('auto_resolve_after' => 30, 'send_inactivity_resolution_message' => false,
                                        'completion_signal_enabled' => true, 'completion_grace_minutes' => 5)
    expect(service.perform).to eq(:completed)
  end

  it 'adds no knowledge, inboxes, tools, consumption or messages and never calls AI' do
    expect(Captain::Assistant::AgentRunnerService).not_to receive(:new)
    expect(RubyLLM).not_to receive(:chat)
    account.update!(plan: plan)
    assistant = account.captain_assistants.sole
    expect([assistant.inboxes, assistant.documents, assistant.responses, assistant.custom_tools, assistant.scenarios]).to all(be_empty)
    expect([AiUsageReservation.count, AiUsageEvent.count, Message.count]).to eq([0, 0, 0])
  end

  it 'provisions a new account created with an eligible plan after its flags are synchronized' do
    fresh = create(:account, plan: plan)
    expect(fresh.captain_assistants.count).to eq(1)
    expect(fresh.reload).to be_feature_captain_integration
  end

  it 'keeps markers and the onboarding pointer when the original instance later saves other settings' do
    fresh = create(:account, plan: plan, custom_attributes: { 'onboarding_version' => 2, 'onboarding_step' => 'assistant' })
    assistant = fresh.captain_assistants.sole
    expect(fresh).not_to be_changed
    fresh.update!(reporting_timezone: 'America/Guayaquil', custom_attributes: fresh.custom_attributes.merge('business_type' => 'commerce'))
    expect(fresh.reload.settings[described_class::COMPLETED_KEY]).to be(true)
    expect(fresh.custom_attributes['onboarding_assistant_id']).to eq(assistant.id)
  end

  it 'reuses the new visible assistant during explicit onboarding instead of exhausting its only slot' do
    fresh = create(:account, plan: plan, custom_attributes: { 'onboarding_version' => 2, 'onboarding_step' => 'assistant' })
    fresh.enable_features!('captain_integration_v2')
    original = fresh.captain_assistants.sole
    draft = Onboarding::CaptainDraftService.new(account: fresh, name: 'Elegido', goal: 'Ayudar al equipo', tone: 'brief').perform
    expect(draft.id).to eq(original.id)
    expect(draft.name).to eq('Elegido')
    expect(fresh.captain_assistants.count).to eq(1)
    expect(draft.inboxes).to be_empty
  end

  it 'does not use pre-sync Captain defaults when the assigned plan disables Captain' do
    plan.update!(feature_keys: ['automations'])
    fresh = create(:account, plan: plan, feature_captain_integration: true)
    expect(fresh.reload).not_to be_feature_captain_integration
    expect(fresh.captain_assistants).to be_empty
  end

  it 'waits for direct activation and does not rename edited assistants or recreate deleted ones' do
    expect(service.perform).to eq(:ineligible)
    account.enable_features!('captain_integration')
    assistant = account.captain_assistants.sole
    assistant.update!(name: 'Personalizado')
    account.update!(name: 'Otra tienda')
    expect(assistant.reload).to have_attributes(name: 'Personalizado', product_name: 'Mi Tienda')
    assistant.destroy!
    account.disable_features!('captain_integration')
    account.enable_features!('captain_integration')
    expect(service.perform(include_existing: true)).to eq(:completed)
    expect(account.captain_assistants).to be_empty
    expect(Captain::Copilot::AssistantResolver.new(account: account).perform).to be_internal
  end

  it 'leaves old accounts untouched on flags, plan changes and rename' do
    account.update!(settings: {})
    account.enable_features!('captain_integration')
    account.update!(plan: plan, name: 'Antigua')
    original_settings = account.reload.settings.deep_dup
    expect(service.perform).to eq(:existing_account)
    expect(account.captain_assistants).to be_empty
    expect(service.perform(include_existing: true, dry_run: true)).to eq(:created)
    expect(account.reload.settings).to eq(original_settings)
    expect(service.perform(include_existing: true)).to eq(:created)
    expect(service.perform(include_existing: true)).to eq(:completed)
  end

  it 'marks an existing visible assistant as completed without changing it or internal history' do
    internal = Captain::Copilot::AssistantResolver.new(account: account).perform
    thread = create(:captain_copilot_thread, account: account, assistant: internal)
    visible = create(:captain_assistant, account: account, name: 'Elegido')
    original = visible.attributes
    account.enable_features!('captain_integration')
    expect(account.captain_assistants.pluck(:id)).to eq([visible.id])
    expect(visible.reload.attributes).to eq(original)
    expect(thread.reload.assistant).to eq(internal)
    expect(internal.reload).to be_internal
    visible.destroy!
    expect(service.perform(include_existing: true)).to eq(:completed)
  end

  it 'preserves internal history when provisioning a visible assistant' do
    internal = Captain::Copilot::AssistantResolver.new(account: account).perform
    thread = create(:captain_copilot_thread, account: account, assistant: internal)
    account.enable_features!('captain_integration')
    expect(account.captain_assistants.count).to eq(1)
    expect(thread.reload.assistant).to eq(internal)
    expect(account.internal_captain_assistants.sole).to eq(internal)
    expect(Captain::Copilot::AssistantResolver.new(account: account).perform).to eq(account.captain_assistants.sole)
  end

  it 'skips zero visible capacity without marking completion and retries on a later plan' do
    plan.update!(max_captain_assistants: 0)
    account.update!(plan: plan)
    expect(service.perform).to eq(:limit_reached)
    expect(account.reload.settings).not_to have_key(described_class::COMPLETED_KEY)
    expect(Captain::Copilot::AssistantResolver.new(account: account).perform).to be_internal
    next_plan = Plan.create!(name: 'Next', slug: 'captain-next', feature_keys: ['captain_integration'], max_captain_assistants: 1)
    account.update!(plan: next_plan)
    expect(account.captain_assistants.count).to eq(1)
  end

  it 'respects the existing unlimited contract for accounts without a plan' do
    account.enable_features!('captain_integration')
    expect(account.plan).to be_nil
    expect(account.captain_assistants.count).to eq(1)
  end

  it 'respects a plan with an explicitly unlimited visible assistant allowance' do
    plan.update!(limits: { 'max_captain_assistants' => nil })
    account.update!(plan: plan)
    expect(account.plan_limit(:max_captain_assistants)).to be_nil
    expect(account.captain_assistants.count).to eq(1)
  end

  it 'does not write in a dry run, including when a visible assistant already exists' do
    account.update!(settings: {})
    account.enable_features!('captain_integration')
    visible = create(:captain_assistant, account: account)
    original_settings = account.reload.settings.deep_dup
    expect(service.perform(include_existing: true, dry_run: true)).to eq(:already_visible)
    expect(account.reload.settings).to eq(original_settings)
    expect(account.captain_assistants.sole).to eq(visible)
  end

  it 'rolls back the assistant if recording completion fails and surfaces the error' do
    account.update!(settings: {})
    account.enable_features!('captain_integration')
    original_settings = account.reload.settings.deep_dup
    allow(account).to receive(:update!).and_raise(ActiveRecord::RecordInvalid.new(account))
    expect { service.perform(include_existing: true) }.to raise_error(ActiveRecord::RecordInvalid)
    expect(account.reload.captain_assistants.count).to eq(0)
    expect(account.settings).to eq(original_settings)
  end

  it 'provisions on an active exception and preserves completion when the exception expires' do
    plan.update!(feature_keys: ['automations'])
    account.update!(plan: plan)
    override = AccountFeatureOverride.create!(account: account, created_by: create(:user),
                                              feature_key: 'captain_integration', enabled: true,
                                              reason: 'Test exception', expires_at: 1.day.from_now)
    Plans::AccountFeatureSync.call(account)
    assistant = account.captain_assistants.sole
    override.update!(expires_at: 1.day.ago)
    Plans::AccountFeatureSync.call(account)
    expect(account.reload).not_to be_feature_captain_integration
    expect(account.captain_assistants.sole).to eq(assistant)
    expect(service.perform).to eq(:completed)
  end
end
