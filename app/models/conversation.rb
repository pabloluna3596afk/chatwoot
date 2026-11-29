# == Schema Information
#
# Table name: conversations
#
#  id                     :integer          not null, primary key
#  additional_attributes  :jsonb
#  ai_assignee_type       :string
#  agent_last_seen_at     :datetime
#  assignee_last_seen_at  :datetime
#  cached_label_list      :text
#  contact_last_seen_at   :datetime
#  custom_attributes      :jsonb
#  first_reply_created_at :datetime
#  identifier             :string
#  last_activity_at       :datetime         not null
#  last_message_at        :datetime
#  priority               :integer
#  snoozed_until          :datetime
#  status                 :integer          default("open"), not null
#  status_changed_at      :datetime
#  uuid                   :uuid             not null
#  waiting_since          :datetime
#  created_at             :datetime         not null
#  updated_at             :datetime         not null
#  account_id             :integer          not null
#  assignee_agent_bot_id  :bigint
#  assignee_id            :integer
#  campaign_id            :bigint
#  contact_id             :bigint
#  contact_inbox_id       :bigint
#  display_id             :integer          not null
#  inbox_id               :integer          not null
#  sla_policy_id          :bigint
#  team_id                :bigint
#
# Indexes
#
#  conv_acid_inbid_stat_asgnid_idx                    (account_id,inbox_id,status,assignee_id)
#  index_conversations_on_account_id                  (account_id)
#  index_conversations_on_account_id_and_display_id   (account_id,display_id) UNIQUE
#  index_conversations_on_account_newest_message      (account_id,last_message_at DESC NULLS LAST,display_id DESC)
#  index_conversations_on_account_oldest_message      (account_id,last_message_at,display_id)
#  index_conversations_on_assignee_id_and_account_id  (assignee_id,account_id)
#  index_conversations_on_campaign_id                 (campaign_id)
#  index_conversations_on_contact_id                  (contact_id)
#  index_conversations_on_contact_inbox_id            (contact_inbox_id)
#  index_conversations_on_created_at                  (created_at)
#  index_conversations_on_first_reply_created_at      (first_reply_created_at)
#  index_conversations_on_id_and_account_id           (account_id,id)
#  index_conversations_on_identifier_and_account_id   (identifier,account_id)
#  index_conversations_on_inbox_id                    (inbox_id)
#  index_conversations_on_priority                    (priority)
#  index_conversations_on_sla_policy_id               (sla_policy_id) WHERE (sla_policy_id IS NOT NULL)
#  index_conversations_on_status_and_account_id       (status,account_id)
#  index_conversations_on_status_and_priority         (status,priority)
#  index_conversations_on_team_id                     (team_id)
#  index_conversations_on_uuid                        (uuid) UNIQUE
#  index_conversations_on_waiting_since               (waiting_since)
#

class Conversation < ApplicationRecord
  include Labelable
  include LlmFormattable
  include ConversationMessageActivity
  include AssignmentHandler
  include AutoAssignmentHandler
  include ActivityMessageHandler
  include UrlHelper
  include SortHandler
  include PushDataHelper
  include ConversationMuteHelpers
  include Flowable

  CONVERSATION_UPDATED_ADDITIONAL_ATTRIBUTE_KEYS = %w[conversation_language auto_translate_disabled].freeze
  FILTERED_UNREAD_COUNT_ADDITIONAL_ATTRIBUTE_KEYS = %w[browser_language conversation_language mail_subject referer].freeze
  FILTERED_UNREAD_COUNT_UPDATE_KEYS = %w[
    cached_label_list campaign_id custom_attributes first_reply_created_at label_list last_activity_at priority snoozed_until waiting_since
  ].freeze
  private_constant :CONVERSATION_UPDATED_ADDITIONAL_ATTRIBUTE_KEYS, :FILTERED_UNREAD_COUNT_ADDITIONAL_ATTRIBUTE_KEYS,
                   :FILTERED_UNREAD_COUNT_UPDATE_KEYS

  validates :account_id, presence: true
  validates :inbox_id, presence: true
  validates :contact_id, presence: true
  before_validation :validate_additional_attributes
  before_validation :ensure_exclusive_assignee
  before_validation :clear_captain_handoff_mark
  validates :additional_attributes, jsonb_attributes_length: true
  validates :custom_attributes, jsonb_attributes_length: true
  validates :uuid, uniqueness: true
  validate :validate_referer_url
  validate :validate_business_rules_on_status_change, if: :will_save_change_to_status?

  enum :status, { open: 0, resolved: 1, pending: 2, snoozed: 3 }
  enum :priority, { low: 0, medium: 1, high: 2, urgent: 3 }

  # Captain answers a pending conversation it owns: upstream's typed AI assignee (assigned automatically when Captain
  # engages a new conversation, or by an agent from the assignment dropdown).
  CAPTAIN_ATTENDED_SQL = "(conversations.status = #{statuses[:pending]} AND " \
                         "COALESCE(conversations.ai_assignee_type, '') = 'Captain::Assistant')".freeze
  # The dashboard "Sin asignar" queue: develop's without_human_assignee (AgentBot-owned rows stay in it) minus what Captain attends.
  QUEUE_UNASSIGNED_SQL = "conversations.assignee_id IS NULL AND NOT #{CAPTAIN_ATTENDED_SQL}".freeze

  scope :unassigned, -> { where(assignee_id: nil, assignee_agent_bot_id: nil) }
  scope :attended_by_ai, -> { where(CAPTAIN_ATTENDED_SQL) }
  # The status an agent sees: a conversation Captain attends reads as open (see #display_status). The real status of
  # those rows stays pending, so "open" also lists them and "pending" leaves them out.
  scope :displayed_as, lambda { |status|
    case status.to_s
    when 'open' then where("conversations.status = #{statuses[:open]} OR #{CAPTAIN_ATTENDED_SQL}")
    when 'pending' then where(status: :pending).where.not(CAPTAIN_ATTENDED_SQL)
    else where(status: status)
    end
  }
  scope :queue_unassigned, -> { where(QUEUE_UNASSIGNED_SQL) }
  scope :assigned, -> { where.not(assignee_id: nil).or(where.not(assignee_agent_bot_id: nil)) }
  scope :without_human_assignee, -> { where(assignee_id: nil) }
  scope :with_human_assignee, -> { where.not(assignee_id: nil) }
  scope :assigned_to, ->(agent) { where(assignee_id: agent.id) }
  scope :sort_on_unread, lambda { |_direction|
    order(unread_messages_count_arel.desc).sort_on_last_activity_at('desc')
  }
  scope :sort_on_last_message_from, lambda { |direction|
    dir = direction.to_s.casecmp('asc').zero? ? 'ASC' : 'DESC'
    activity_type = Message.message_types[:activity]
    last_msgs = Message.except(:order)
                       .where.not(message_type: activity_type)
                       .select('DISTINCT ON (conversation_id) conversation_id, message_type')
                       .order('conversation_id, created_at DESC')
    joins(
      "LEFT JOIN (#{last_msgs.to_sql}) AS last_msgs ON last_msgs.conversation_id = conversations.id"
    ).order(
      Arel::Nodes::SqlLiteral.new(
        sanitize_sql_for_order(
          "(last_msgs.message_type IS NULL), last_msgs.message_type #{dir}, conversations.last_activity_at DESC"
        )
      )
    )
  }
  scope :order_on_custom_attribute, lambda { |attribute_key, direction, numeric: false|
    # attribute_key is whitelisted by Conversations::Sort before calling this scope.
    quoted_key = connection.quote(attribute_key)
    expression = if numeric
                   raw = "NULLIF(BTRIM(\"conversations\".\"custom_attributes\"->>#{quoted_key}), '')"
                   cleaned = "NULLIF(regexp_replace(#{raw}, '[^0-9.\\-]+', '', 'g'), '')"
                   "CASE WHEN #{cleaned} ~ '^-?[0-9]+(\\.[0-9]+)?$' THEN (#{cleaned})::numeric ELSE NULL END"
                 else
                   "\"conversations\".\"custom_attributes\"->>#{quoted_key}"
                 end

    order(
      Arel::Nodes::SqlLiteral.new(
        sanitize_sql_for_order("#{expression} #{direction} NULLS LAST")
      )
    )
  }
  scope :unattended, -> { where(first_reply_created_at: nil).or(where.not(waiting_since: nil)) }
  scope :resolvable_not_waiting, lambda { |auto_resolve_after|
    return none if auto_resolve_after.to_i.zero?

    open.where('last_activity_at < ? AND waiting_since IS NULL', Time.now.utc - auto_resolve_after.minutes)
  }
  scope :resolvable_all, lambda { |auto_resolve_after|
    return none if auto_resolve_after.to_i.zero?

    open.where('last_activity_at < ?', Time.now.utc - auto_resolve_after.minutes)
  }

  scope :last_user_message_at, lambda {
    joins(
      "INNER JOIN (#{last_messaged_conversations.to_sql}) AS grouped_conversations
      ON grouped_conversations.conversation_id = conversations.id"
    ).sort_on_last_user_message_at
  }

  belongs_to :account
  belongs_to :inbox
  belongs_to :assignee, class_name: 'User', optional: true, inverse_of: :assigned_conversations
  belongs_to :ai_assignee,
             polymorphic: true,
             foreign_key: :assignee_agent_bot_id,
             foreign_type: :ai_assignee_type,
             optional: true
  belongs_to :contact
  belongs_to :contact_inbox
  belongs_to :team, optional: true
  belongs_to :campaign, optional: true

  has_many :mentions, dependent: :destroy_async
  has_many :messages, dependent: :destroy_async, autosave: true
  has_one :csat_survey_response, dependent: :destroy_async
  has_many :conversation_participants, dependent: :destroy_async
  has_many :notifications, as: :primary_actor, dependent: :destroy_async
  has_many :attachments, through: :messages
  has_many :reporting_events, dependent: :destroy_async
  has_many :internal_tasks, dependent: :destroy_async
  has_many :automation_rule_pending_executions, dependent: :delete_all

  before_save :ensure_snooze_until_reset
  before_save :set_status_changed_at
  before_create :determine_conversation_status
  before_create :ensure_waiting_since

  after_update_commit :execute_after_update_commit_callbacks
  after_create_commit :notify_conversation_creation
  after_create_commit :load_attributes_created_by_db_triggers
  after_create_commit :inherit_contact_labels
  before_destroy :set_unread_count_deletion_data
  after_destroy_commit :notify_conversation_deletion

  delegate :auto_resolve_after, to: :account

  def can_reply?
    Conversations::MessageWindowService.new(self).can_reply?
  end

  def language
    additional_attributes&.dig('conversation_language')
  end

  # Be aware: The precision of created_at and last_activity_at may differ from Ruby's Time precision.
  # Our DB column (see schema) stores timestamps with second-level precision (no microseconds), so
  # if you assign a Ruby Time with microseconds, the DB will truncate it. This may cause subtle differences
  # if you compare or copy these values in Ruby, also in our specs
  # So in specs rely on to be_with(1.second) instead of to eq()
  # TODO: Migrate to use a timestamp with microsecond precision
  def last_activity_at
    self[:last_activity_at] || created_at
  end

  def last_incoming_message
    messages.where(account_id: account_id)&.incoming&.last
  end

  def toggle_status
    # FIXME: implement state machine with aasm
    self.status = open? ? :resolved : :open
    self.status = :open if pending? || snoozed?
    save
  end

  def toggle_priority(priority = nil)
    self.priority = priority.presence
    save
  end

  def bot_handoff!(dispatch_event: true, routing: nil)
    # Best-effort eligibility check, not a lock against concurrent takeovers.
    # The dashboard checks assignment/status again before playing the alert.
    return false unless pending?

    update(waiting_since: Time.current) if waiting_since.blank?
    apply_handoff_routing(routing) if routing
    # Set before open! so the mark and the status change travel in the same save and event.
    self.captain_handed_off_at = Time.current if captain_attended? && assignee_id.blank?
    self.ai_assignee = nil
    open!
    dispatch_bot_handoff_event if dispatch_event
  end

  def dispatch_bot_handoff_event
    dispatcher_dispatch(CONVERSATION_BOT_HANDOFF)
  end

  def unread_messages
    agent_last_seen_at.present? ? messages.created_since(agent_last_seen_at) : messages
  end

  def assignee_unread_messages
    assignee_last_seen_at.present? ? messages.created_since(assignee_last_seen_at) : messages
  end

  def unread_incoming_messages
    unread_messages.where(account_id: account_id).incoming.last(10)
  end

  def cached_label_list_array
    (cached_label_list || '').split(',').map(&:strip)
  end

  def notifiable_assignee_change?
    return false unless saved_change_to_assignee_id?
    return false if assignee_id.blank?
    return false if self_assign?(assignee_id)

    true
  end

  # Virtual attribute till we switch completely to polymorphic assignee
  def assignee_type
    return ai_assignee_type if ai_assignee_type.present?
    return 'User' if assignee_id.present?

    nil
  end

  def assigned_entity
    ai_assignee || assignee
  end

  # An external AgentBot owns the conversation; Captain ownership is reported by captain_state.
  def bot_handling?
    ai_assignee_type == 'AgentBot'
  end

  def captain_assigned?
    ai_assignee_type == 'Captain::Assistant'
  end

  def captain_attended?
    pending? && captain_assigned?
  end

  # What the dashboard shows as the status: Captain answering a conversation is, for the agent, an open conversation.
  # Everything that acts on the status (reply box, take-over, jobs) keeps using #status.
  def display_status
    captain_attended? ? 'open' : status
  end

  def captain_escalated?
    captain_handed_off_at.present? && open? && assignee_id.blank?
  end

  # 'ai' while Captain answers, 'escalated' after it handed off and nobody has taken it, nil otherwise.
  def captain_state
    return 'ai' if captain_attended?

    'escalated' if captain_escalated?
  end

  # Assistant shown on the card while Captain answers (nil once a person or another bot owns the conversation).
  def captain_assistant_data
    return unless captain_state == 'ai'

    assistant = ai_assignee
    return if assistant.blank?

    { id: assistant.id, name: assistant.name, thumbnail: assistant.avatar_or_default_url }
  end

  def tweet?
    inbox.inbox_type == 'Twitter' && additional_attributes['type'] == 'tweet'
  end

  def self.unread_messages_count_arel
    messages = Message.arel_table
    conversations = arel_table
    unread_messages = messages
                      .project(messages[:id].count)
                      .where(unread_messages_condition(messages, conversations))

    Arel::Nodes::Grouping.new(unread_messages.ast)
  end

  def self.unread_messages_condition(messages, conversations)
    messages[:conversation_id].eq(conversations[:id])
                              .and(messages[:account_id].eq(conversations[:account_id]))
                              .and(messages[:message_type].eq(Message.message_types[:incoming]))
                              .and(
                                conversations[:agent_last_seen_at].eq(nil)
                                  .or(messages[:created_at].gt(conversations[:agent_last_seen_at]))
                              )
  end

  def recent_messages
    messages.chat.last(5)
  end

  def csat_survey_link
    "#{ENV.fetch('FRONTEND_URL', nil)}/survey/responses/#{uuid}"
  end

  def dispatch_conversation_updated_event(previous_changes = nil)
    dispatcher_dispatch(CONVERSATION_UPDATED, previous_changes)
  end

  private

  def apply_handoff_routing(routing)
    if routing.team
      self.team = routing.team
      self.assignee = routing.assignee || find_assignee_from_team
    elsif routing.assignee
      self.assignee = routing.assignee
    end
    self.priority = routing.priority if routing.priority && !high? && !urgent?
    self.additional_attributes = additional_attributes.except('captain_previous_assignee_id')
  end

  def execute_after_update_commit_callbacks
    handle_resolved_status_change
    notify_status_change
    create_activity
    invalidate_filtered_unread_count_conversation
    notify_conversation_updation
    enqueue_formula_recompute
  end

  def enqueue_formula_recompute
    return unless saved_change_to_custom_attributes?

    # Per-record only — account-wide jobs are reserved for formula definition
    # changes and manual Recalculate. Writing formula results uses update_columns
    # so this path cannot amplify into another full-account walk.
    CustomAttributes::RecomputeConversationFormulasJob.perform_later(id)
    CustomAttributes::RecomputeContactFormulasJob.perform_later(contact_id) if contact_id.present?
  end

  def handle_resolved_status_change
    # When conversation is resolved, clear waiting_since using update_column to avoid callbacks
    return unless saved_change_to_status? && status == 'resolved'

    # rubocop:disable Rails/SkipsModelValidations
    update_column(:waiting_since, nil)
    # rubocop:enable Rails/SkipsModelValidations
  end

  def ensure_snooze_until_reset
    self.snoozed_until = nil unless snoozed?
  end

  def validate_business_rules_on_status_change
    result = Conversations::BusinessRulesGuard.new(conversation: self, new_status: status).perform
    return if result.ok?

    result.errors.each do |err|
      errors.add(:status, business_rule_error_message(err))
    end
  end

  def business_rule_error_message(err)
    case err[:code]
    when 'required_on_resolve', 'require_attributes_on_status', 'if_attribute_then_require'
      "missing_attribute:#{err[:attribute_key]}"
    when 'require_reason_attribute'
      "missing_reason_attribute:#{err[:attribute_key]}"
    when 'require_private_note'
      'missing_private_note'
    when 'forbid_status_if'
      "forbidden_label:#{err[:label]}"
    when 'require_assignee_on_status'
      'missing_assignee'
    else
      err[:code].to_s
    end
  end

  def set_status_changed_at
    self.status_changed_at = Time.current if new_record? || status_changed?
  end

  def ensure_waiting_since
    self.waiting_since = created_at
  end

  def validate_additional_attributes
    self.additional_attributes = {} unless additional_attributes.is_a?(Hash)
  end

  # A conversation has one owner: a human or an AI. Assigning a human clears the
  # AI owner.
  #
  # The elsif reads as the mirror rule — "assigning an AI clears the human" — but
  # it is inert: it only runs when assignee_id is already blank, and then assigns
  # nil to it. This callback is therefore equivalent to upstream's
  # reset_agent_bot_when_assignee_present, under a different name. It is kept so
  # the intent stays written down where the rule lives.
  #
  # WHAT THIS MEANS TODAY: the human wins. Assigning a bot to a conversation that
  # already has an agent drops the bot silently. Anything handing a conversation
  # to an external bot must clear the assignee first rather than set ai_assignee alone —
  # AssignmentService does this on the handoff path; nothing else may skip it.
  #
  # WHEN THIS WILL CLASH: upstream made ai_assignee polymorphic as groundwork for
  # making Captain assignable, and Captain is meant to work alongside an agent.
  # Once that lands, this callback clears Captain the moment an agent is assigned.
  # Narrow the rule by owner type then, rather than dropping it, so an autonomous
  # bot stays exclusive while an assistant may coexist:
  #
  #   return if assignee_id.blank?
  #   self.ai_assignee = nil unless ai_assignee_type == 'Captain::Assistant'
  #
  # If an external bot ever needs to take a conversation over from an agent, that is the
  # opposite change — making the elsif real — and it belongs in its own commit
  # with its own tests, not folded into an upstream merge.
  def ensure_exclusive_assignee
    if assignee_id.present? || reopened_from_external_bot?
      # Clears the owner type alongside the id: assigning only the id would leave
      # ai_assignee_type set and the polymorphic association pointing at nothing.
      self.ai_assignee = nil
    elsif assignee_agent_bot_id.present?
      self.assignee_id = nil
    end
  end

  # An external bot must not keep owning a conversation that reopens (bulk reopen, macros, automation,
  # snooze expiry, incoming messages): it goes back to the human queue. Captain is excluded on purpose:
  # it may stay on an open conversation (see the note above).
  def reopened_from_external_bot?
    status_changed? && open? && ai_assignee_type == 'AgentBot'
  end

  def clear_captain_handoff_mark
    self.captain_handed_off_at = nil if captain_handed_off_at.present? && (assignee_id.present? || resolved? || pending?)
    self.additional_attributes = additional_attributes.except('captain_reopened_at', 'captain_previous_assignee_id') if resolved?
  end

  def determine_conversation_status
    self.status = :resolved and return if contact.blocked?

    return handle_campaign_status if campaign.present?

    set_active_bot_conversation if inbox.active_bot?
  end

  def handle_campaign_status
    set_active_bot_conversation if campaign.sender_id.nil? && inbox.active_bot?
  end

  def set_active_bot_conversation
    # TODO: make this an inbox config instead of assuming bot conversations should start as pending
    self.status = :pending
    return unless inbox.agent_bot_inbox&.active? && assignee_id.blank?

    self.ai_assignee = inbox.agent_bot
  end

  def notify_conversation_creation
    dispatcher_dispatch(CONVERSATION_CREATED)
  end

  def inherit_contact_labels
    Conversations::InheritContactLabelsService.new(conversation: self).perform
  end

  def notify_conversation_deletion
    return if @unread_count_deletion_data.blank?

    Rails.configuration.dispatcher.dispatch(CONVERSATION_DELETED, Time.zone.now, conversation_data: @unread_count_deletion_data)
  end

  def notify_conversation_updation
    return unless previous_changes.keys.present? && allowed_keys?

    dispatch_conversation_updated_event(previous_changes)
  end

  def list_of_keys
    %w[team_id assignee_id assignee_agent_bot_id ai_assignee_type status snoozed_until custom_attributes label_list waiting_since
       first_reply_created_at priority captain_handed_off_at]
  end

  def allowed_keys?
    previous_changes.keys.intersect?(list_of_keys) ||
      additional_attributes_changed?(CONVERSATION_UPDATED_ADDITIONAL_ATTRIBUTE_KEYS)
  end

  def invalidate_filtered_unread_count_conversation
    return unless filtered_unread_count_update?

    ::Conversations::UnreadCounts::FilteredCountInvalidator.new(account).conversation_changed!
  end

  def filtered_unread_count_update?
    previous_changes.keys.intersect?(FILTERED_UNREAD_COUNT_UPDATE_KEYS) ||
      additional_attributes_changed?(FILTERED_UNREAD_COUNT_ADDITIONAL_ATTRIBUTE_KEYS)
  end

  def additional_attributes_changed?(keys)
    Array(previous_changes['additional_attributes']).compact.any? { |attributes| attributes.keys.intersect?(keys) }
  end

  def load_attributes_created_by_db_triggers
    # Display id is set via a trigger in the database
    # So we need to specifically fetch it after the record is created
    # We can't use reload because it will clear the previous changes, which we need for the dispatcher
    obj_from_db = self.class.find(id)
    self[:display_id] = obj_from_db[:display_id]
    self[:uuid] = obj_from_db[:uuid]
  end

  def notify_status_change
    {
      CONVERSATION_OPENED => -> { saved_change_to_status? && open? },
      CONVERSATION_RESOLVED => -> { saved_change_to_status? && resolved? },
      CONVERSATION_STATUS_CHANGED => -> { saved_change_to_status? },
      CONVERSATION_READ => -> { saved_change_to_contact_last_seen_at? },
      CONVERSATION_CONTACT_CHANGED => -> { saved_change_to_contact_id? }
    }.each do |event, condition|
      condition.call && dispatcher_dispatch(event, status_change)
    end
  end

  def dispatcher_dispatch(event_name, changed_attributes = nil)
    Rails.configuration.dispatcher.dispatch(event_name, Time.zone.now, conversation: self, notifiable_assignee_change: notifiable_assignee_change?,
                                                                       changed_attributes: changed_attributes,
                                                                       performed_by: Current.executed_by)
  end

  def set_unread_count_deletion_data
    @unread_count_deletion_data = {
      id: id,
      account_id: account_id,
      inbox_id: inbox_id,
      assignee_id: assignee_id,
      team_id: team_id,
      cached_label_list: cached_label_list
    }
  end

  def conversation_status_changed_to_open?
    return false unless open?
    # saved_change_to_status? method only works in case of update
    return true if previous_changes.key?(:id) || saved_change_to_status?
  end

  def create_label_change(user_name)
    return unless user_name

    previous_labels, current_labels = previous_changes[:label_list]
    return unless (previous_labels.is_a? Array) && (current_labels.is_a? Array)

    create_label_added(user_name, current_labels - previous_labels)
    create_label_removed(user_name, previous_labels - current_labels)
  end

  def validate_referer_url
    return unless additional_attributes['referer']

    self['additional_attributes']['referer'] = nil unless url_valid?(additional_attributes['referer'])
  end

  # creating db triggers
  trigger.before(:insert).for_each(:row) do
    "NEW.display_id := nextval('conv_dpid_seq_' || NEW.account_id);"
  end
end

Conversation.include_mod_with('Audit::Conversation')
Conversation.include_mod_with('Concerns::Conversation')
Conversation.prepend_mod_with('Conversation')
