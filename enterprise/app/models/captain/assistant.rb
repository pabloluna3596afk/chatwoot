# == Schema Information
#
# Table name: captain_assistants
#
#  id                  :bigint           not null, primary key
#  config              :jsonb            not null
#  description         :text
#  guardrails          :jsonb
#  name                :string           not null
#  response_guidelines :jsonb
#  created_at          :datetime         not null
#  updated_at          :datetime         not null
#  account_id          :bigint           not null
#
# Indexes
#
#  index_captain_assistants_on_account_id  (account_id)
#
# rubocop:disable Metrics/ClassLength
class Captain::Assistant < ApplicationRecord
  DESCRIPTION_LENGTH_LIMIT = 500
  CITATION_SOURCES_STATE_KEY = :captain_v2_citation_sources
  AUTO_RESOLVE_MODES = %w[disabled legacy evaluated].freeze
  DEFAULT_INACTIVITY_THRESHOLD_MINUTES = 60
  MINIMUM_INACTIVITY_THRESHOLD_MINUTES = 5
  MAXIMUM_INACTIVITY_THRESHOLD_MINUTES = 1.day.in_minutes.to_i
  INACTIVITY_THRESHOLD_STEP_MINUTES = 5
  RESPONSE_WINDOWS = %w[always business_hours outside_business_hours].freeze
  DEFAULT_MAX_REPLIES = 20
  DEFAULT_REPLY_DELAY_SECONDS = 6
  MAX_REPLY_DELAY_SECONDS = 30
  APPOINTMENT_TOOL_IDS = %w[
    check_availability propose_appointment book_appointment appointment_list reschedule_appointment cancel_appointment
    confirm_appointment
  ].freeze

  MESSAGING_TOOL_IDS = %w[flow_catalog send_flow template_catalog send_template].freeze

  class LimitExceededError < StandardError; end

  include Avatarable
  include Concerns::CaptainToolsHelpers
  include Concerns::Agentable

  self.table_name = 'captain_assistants'

  belongs_to :account
  has_many :documents, class_name: 'Captain::Document', dependent: :destroy_async
  has_many :responses, class_name: 'Captain::AssistantResponse', dependent: :destroy_async
  has_many :faq_suggestions, class_name: 'Captain::FaqSuggestion', dependent: :destroy_async
  has_many :captain_inboxes,
           class_name: 'CaptainInbox',
           foreign_key: :captain_assistant_id,
           dependent: :destroy_async
  has_many :inboxes,
           through: :captain_inboxes
  has_many :messages, as: :sender, dependent: :nullify
  has_many :copilot_threads, dependent: :destroy_async
  has_many :mcp_servers, class_name: 'Captain::McpServer', dependent: :destroy_async
  has_many :custom_tools, class_name: 'Captain::CustomTool', dependent: :destroy_async
  has_many :scenarios, class_name: 'Captain::Scenario', dependent: :destroy_async
  has_many :decisions, class_name: 'Captain::Decision', dependent: :nullify
  has_many :agent_sessions, class_name: 'Captain::AgentSession', dependent: :destroy_async
  has_many :conversation_outcomes, dependent: :destroy_async
  has_many :assigned_conversations, as: :ai_assignee, class_name: '::Conversation', foreign_key: :assignee_agent_bot_id,
                                    dependent: :nullify, inverse_of: :ai_assignee

  store_accessor :config, :temperature, :feature_faq, :feature_memory, :feature_contact_attributes, :product_name,
                 :auto_resolve_mode, :auto_resolve_after, :send_inactivity_resolution_message, :response_window,
                 :max_replies_per_conversation, :reply_delay_seconds

  before_validation :set_default_auto_resolve_mode, on: :create
  before_validation :set_new_closure_defaults, on: :create
  before_validation :normalize_auto_resolve_after
  before_validation :normalize_appointments_config
  before_validation :normalize_followup_config
  before_create :ensure_within_plan_limit
  after_update_commit -> { account.update_cache_key('inbox') }, if: :saved_change_to_name?
  after_destroy_commit -> { account.update_cache_key('inbox') }

  validates :name, presence: true
  validates :description, presence: true, length: { maximum: DESCRIPTION_LENGTH_LIMIT }
  validates :account_id, presence: true
  validates_with Captain::AudienceValidator
  validates_with Captain::AppointmentsValidator
  validates_with Captain::FollowupValidator
  validates_with Captain::MessagingValidator
  validates_with Captain::HandoffValidator
  validate :validate_response_window
  validate :validate_max_replies_per_conversation
  validate :validate_reply_delay_seconds
  validate :validate_completion_settings
  validate :validate_loop_guard_settings
  validates :auto_resolve_mode, inclusion: { in: AUTO_RESOLVE_MODES }
  validates :send_inactivity_resolution_message, inclusion: { in: [true, false] }
  validates :auto_resolve_after,
            numericality: {
              only_integer: true,
              greater_than_or_equal_to: MINIMUM_INACTIVITY_THRESHOLD_MINUTES,
              less_than_or_equal_to: MAXIMUM_INACTIVITY_THRESHOLD_MINUTES
            },
            allow_nil: true

  scope :ordered, -> { order(created_at: :desc) }

  scope :for_account, ->(account_id) { where(account_id: account_id).customer_visible }
  scope :internal, -> { where('config @> ?', { internal: true }.to_json) }
  scope :customer_visible, -> { where.not('config @> ?', { internal: true }.to_json) }

  def internal?
    config['internal'] == true
  end

  def handoff_routing
    %w[new reopened].index_with do |kind|
      { 'mode' => 'inbox', 'team_id' => nil }.merge(config.fetch('handoff_routing', {}).fetch(kind, {}))
    end
  end

  def handoff_priority
    config.fetch('handoff_priority', 'off')
  end

  def available_name
    name
  end

  def appointments
    Captain::AppointmentsSettings.new(config['appointments'])
  end

  def followup
    Captain::FollowupSettings.new(config['followup'])
  end

  def messaging
    Captain::MessagingSettings.new(config['messaging'])
  end

  # One switch for every Captain message that, outside the 24 h window, has to be a paid WhatsApp template
  # (appointment reminders, re-engagement). Off unless the owner turned it on.
  def allow_paid_templates?
    config['allow_paid_templates'] == true
  end

  # Whether Captain may send Flows and templates in this inbox: a WhatsApp inbox the assistant is connected to and the
  # owner switched on (the settings of what it may send are Captain::MessagingSettings).
  def messaging_active_in?(inbox)
    inbox.channel_type == 'Channel::Whatsapp' && messaging.entry_for(inbox.id).present? && captain_inboxes.exists?(inbox_id: inbox.id)
  end

  # The tools to send them (the runner adds them in a conversation of such an inbox).
  def messaging_tools
    MESSAGING_TOOL_IDS.map { |tool_id| self.class.resolve_tool_class(tool_id).new(self) }
  end

  def appointments_active_in?(inbox)
    captain_inboxes.find_by(inbox_id: inbox.id)&.appointments_active? || false
  end

  # The tools Captain gets in a conversation whose inbox has appointments active (the runner adds them).
  def appointment_tools
    APPOINTMENT_TOOL_IDS.map { |tool_id| self.class.resolve_tool_class(tool_id).new(self) }
  end

  # Why this assistant cannot answer right now, or nil when it can. :missing_key means the
  # installation has no AI key; :quota_exhausted means the account has no responses left.
  def paused_reason
    return :missing_key unless Llm::Config.api_key_configured?
    return :quota_exhausted unless account.usage_limits[:captain][:responses][:current_available].positive?

    nil
  end

  # Replies Captain may send in one conversation before it says goodbye and hands off. 0 means no limit.
  def max_replies
    value = config['max_replies_per_conversation']
    value.blank? ? DEFAULT_MAX_REPLIES : value.to_i
  end

  def reply_limit_reached?(conversation)
    return false unless max_replies.positive?

    scope = conversation.messages.where(sender: self, private: false, message_type: :outgoing)
    boundary = Captain::Conversation::EpisodeBoundary.last_resolved_at(conversation)
    scope = scope.where('messages.created_at > ?', boundary) if boundary
    scope.select(:id, :content_attributes).count { |message| message.content_attributes.to_h['captain_followup'] != 'nudge' } >= max_replies
  end

  def reply_delay_seconds
    config.fetch('reply_delay_seconds', DEFAULT_REPLY_DELAY_SECONDS)
  end

  def engages?(contact, conversation)
    return false if internal?

    engagement_result(contact, conversation)[:engages]
  end

  def engagement_result(contact, conversation)
    Captain::Audience::Evaluator.new(self, conversation.inbox).result(contact, conversation)
  end

  def responds_to_audience?(contact, conversation)
    return false if internal?

    return true if config['audience'].blank?

    Captain::AudienceMatcher.new(config['audience']).matches?(contact, conversation)
  end

  def available_now?(conversation)
    response_window = config['response_window']
    return true if response_window.blank? || response_window == 'always'

    inbox = conversation.inbox
    return true unless inbox.working_hours_enabled?

    response_window == 'business_hours' ? !inbox.out_of_office? : inbox.out_of_office?
  end

  def auto_resolve_mode
    config.fetch('auto_resolve_mode') { account&.captain_auto_resolve_mode || 'evaluated' }
  end

  def inactive_conversation_resolution_disabled?
    auto_resolve_mode == 'disabled'
  end

  def evaluate_inactive_conversations_before_resolving?
    auto_resolve_mode == 'evaluated'
  end

  def inactivity_threshold_minutes
    return DEFAULT_INACTIVITY_THRESHOLD_MINUTES unless account.feature_enabled?('captain_integration_v2')

    (config['auto_resolve_after'] || DEFAULT_INACTIVITY_THRESHOLD_MINUTES).to_i
  end

  def send_inactivity_resolution_message
    return true unless account.feature_enabled?('captain_integration_v2')

    config.fetch('send_inactivity_resolution_message', true)
  end

  def send_inactivity_resolution_message?
    send_inactivity_resolution_message
  end

  def completion_signal_enabled?
    account.feature_enabled?('captain_integration_v2') && config['completion_signal_enabled'] == true
  end

  def completion_grace_minutes
    config.fetch('completion_grace_minutes', 5)
  end

  def available_agent_tools
    tools = self.class.built_in_agent_tools.dup

    tools.concat(custom_tools.enabled.map(&:to_tool_metadata)) if custom_tools_enabled?

    tools
  end

  def available_tool_ids = available_agent_tools.pluck(:id)

  def known_tool_ids
    self.class.built_in_tool_ids + custom_tools.pluck(:slug)
  end

  def custom_tools_enabled?
    account.feature_enabled?('custom_tools')
  end

  def avatar_or_default_url
    avatar_url.presence || default_avatar_url
  end

  def push_event_data
    assistant_event_data
  end

  def webhook_data
    assistant_event_data
  end

  def customer_visible_citation_urls(citation_document_ids)
    citation_documents = documents.where(id: citation_document_ids.values).index_by(&:id)
    citation_urls = citation_document_ids.transform_values do |document_id|
      citation_documents[document_id.to_i]&.customer_visible_source_url
    end
    citation_urls.compact.transform_keys(&:to_i)
  end

  def citations_enabled?
    config['feature_citation']
  end

  def trusted_citation_urls(run_result)
    return {} unless citations_enabled?

    citation_document_ids = run_result&.context&.dig(:state, CITATION_SOURCES_STATE_KEY) || {}
    customer_visible_citation_urls(citation_document_ids)
  end

  private

  def ensure_within_plan_limit
    return if internal?

    # Guard: do not enforce limit for accounts without a plan (fallback to unlimited)
    return if account.plan.blank?

    # Lock the account row to serialize concurrent creates and prevent exceeding the cap
    Account.lock.find(account_id)
    limit = account.plan_limit(:max_captain_assistants)
    return if limit.nil? || account.captain_assistants.customer_visible.count < limit

    raise LimitExceededError, I18n.t('captain.assistant.limit_exceeded', limit: limit)
  end

  def assistant_event_data
    {
      id: id,
      name: name,
      avatar_url: avatar_or_default_url,
      description: description,
      created_at: created_at,
      type: 'captain_assistant'
    }
  end

  def normalize_auto_resolve_after
    threshold = Integer(auto_resolve_after.to_s, exception: false)
    return unless threshold&.between?(MINIMUM_INACTIVITY_THRESHOLD_MINUTES, MAXIMUM_INACTIVITY_THRESHOLD_MINUTES)

    # Keep API values aligned with the five minute options available in the settings UI.
    self.auto_resolve_after = (threshold.fdiv(INACTIVITY_THRESHOLD_STEP_MINUTES).round * INACTIVITY_THRESHOLD_STEP_MINUTES)
  end

  def normalize_appointments_config
    return unless config['appointments'].is_a?(Hash)

    config['appointments'] = Captain::AppointmentsSettings.normalize(config['appointments'])
  end

  def normalize_followup_config
    return unless config['followup'].is_a?(Hash)

    config['followup'] = Captain::FollowupSettings.normalize(config['followup'])
  end

  def validate_max_replies_per_conversation
    value = config['max_replies_per_conversation']
    return if value.blank?

    errors.add(:config, 'invalid max_replies_per_conversation') unless value.to_s.match?(/\A\d{1,4}\z/)
  end

  def validate_response_window
    response_window = config['response_window']
    return if response_window.blank?

    errors.add(:config, 'invalid response_window') unless RESPONSE_WINDOWS.include?(response_window)
  end

  def validate_loop_guard_settings
    { 'loop_guard_replies' => 4..20, 'loop_guard_window_seconds' => 30..300 }.each do |key, range|
      next unless config.key?(key)
      next if config[key].is_a?(Integer) && range.cover?(config[key])

      errors.add(:config, "#{key} must be an integer in #{range}")
    end
  end

  def validate_completion_settings
    if config.key?('completion_signal_enabled') && [true, false].exclude?(config['completion_signal_enabled'])
      errors.add(:config, 'completion_signal_enabled must be true or false')
    end
    return unless config.key?('completion_grace_minutes')

    value = config['completion_grace_minutes']
    errors.add(:config, 'completion_grace_minutes must be 5, 10 or 15') unless value.is_a?(Integer) && [5, 10, 15].include?(value)
  end

  def validate_reply_delay_seconds
    return unless config.key?('reply_delay_seconds')

    value = config['reply_delay_seconds']
    return if value.is_a?(Integer) && value.between?(0, MAX_REPLY_DELAY_SECONDS)

    errors.add(:config, "reply_delay_seconds must be an integer between 0 and #{MAX_REPLY_DELAY_SECONDS}")
  end

  # Persist new defaults at creation; missing keys on existing assistants keep their historical fallback.
  def set_new_closure_defaults
    return if internal?

    self.config = {
      'auto_resolve_after' => 30,
      'send_inactivity_resolution_message' => false,
      'completion_signal_enabled' => true,
      'completion_grace_minutes' => 5
    }.merge(config)
    return unless config['followup'].nil? || config['followup'].is_a?(Hash)

    config['followup'] = { 'inactivity_after_minutes' => 10 }.merge(config['followup'] || {})
  end

  def set_default_auto_resolve_mode
    return if config.key?('auto_resolve_mode')

    self.auto_resolve_mode = account&.captain_auto_resolve_mode || 'evaluated'
  end

  def agent_name
    name.parameterize(separator: '_')
  end

  def conversation_prompt_context(state)
    inbox = account.inboxes.find_by(id: state.dig(:conversation, :inbox_id))
    return {} unless inbox

    context = {}
    if appointments_active_in?(inbox)
      context[:appointments] = appointments.to_h.merge('buttons' => I18n.t('captain.appointments.buttons', locale: account.locale).stringify_keys)
    end
    context[:messaging] = { 'paid_templates' => allow_paid_templates? } if messaging_active_in?(inbox)
    context[:followup] = followup_prompt_context if followup.inactivity_enabled? && followup.max_nudges.positive?
    context
  end

  # The texts of the two buttons of the "¿Sigues ahí?" message, so the model recognizes the customer's reply.
  def followup_prompt_context
    {
      'continue_text' => I18n.t('captain.followup.continue_button', locale: account.locale),
      'stop_text' => I18n.t('captain.followup.stop_button', locale: account.locale)
    }
  end

  def agent_tools
    [
      self.class.resolve_tool_class('faq_lookup').new(self),
      Captain::Tools::HandoffTool.for_assistant(self),
      *(custom_tools.enabled.map { |custom_tool| custom_tool.tool(self) } if custom_tools_enabled?)
    ]
  end

  def prompt_context
    {
      account_language: account.locale_english_name,
      name: name,
      description: description,
      product_name: config['product_name'].presence || account.name,
      citation_enabled: citations_enabled?,
      scenarios: scenarios.enabled.map do |scenario|
        {
          title: scenario.title,
          key: scenario.handoff_key,
          description: scenario.description
        }
      end,
      response_guidelines: response_guidelines || [],
      guardrails: guardrails || []
    }
  end

  def default_avatar_url
    "#{ENV.fetch('FRONTEND_URL', nil)}/assets/images/dashboard/captain/avatar-light.svg"
  end
end
# rubocop:enable Metrics/ClassLength
