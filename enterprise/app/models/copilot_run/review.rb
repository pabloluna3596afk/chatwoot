# == Schema Information
#
# Table name: copilot_runs
#
#  id                   :bigint           not null, primary key
#  attempts             :integer          default(0), not null
#  context              :jsonb            not null
#  cost_complete        :boolean          default(TRUE), not null
#  error                :string
#  lease_token          :string
#  lease_until          :datetime
#  status               :string           default("queued"), not null
#  total_cost_usd       :decimal(16, 10)  default(0.0), not null
#  transcript           :jsonb            not null
#  type                 :string           not null
#  created_at           :datetime         not null
#  updated_at           :datetime         not null
#  account_id           :bigint           not null
#  copilot_message_id   :bigint
#  copilot_thread_id    :bigint           not null
#  copilot_tool_call_id :bigint
#  source_run_id        :bigint
#  user_id              :bigint           not null
#
# Indexes
#
#  index_copilot_runs_on_account_id            (account_id)
#  index_copilot_runs_on_copilot_message_id    (copilot_message_id) UNIQUE
#  index_copilot_runs_on_copilot_thread_id     (copilot_thread_id)
#  index_copilot_runs_on_copilot_tool_call_id  (copilot_tool_call_id) UNIQUE
#  index_copilot_runs_on_source_run_id         (source_run_id)
#  index_copilot_runs_on_user_id               (user_id)
#
# Reads the conversations of a collection in batches and saves a finding for each. A turn reviews at most
# CONVERSATIONS_PER_TURN of them, and the agent asks to continue for the rest.
class CopilotRun::Review < CopilotRun
  # A review that hits errors still hands its findings to the turn, so it ends incomplete rather than failed.
  STATUSES = %w[queued running reviewing completed incomplete].freeze
  # A conversation whose review fails this many times is marked failed instead of retried.
  MAX_ATTEMPTS = 2

  has_many :findings, class_name: 'CopilotReviewFinding', dependent: :delete_all, inverse_of: :copilot_run
  # request: the agent's message the review follows. turn_start and turn_limit: where the current turn took the review,
  # and how far it may go. reference: the material every conversation is judged against, when the turn gave it.
  # pending_ids: while reviewing, the conversations whose jobs have not finished.
  store_accessor :context, :request, :criteria, :question, :turn_start, :turn_limit, :turn_start_matched, :turn_start_failed,
                 :progress_message_id, :reference, :pending_ids

  validates :status, inclusion: { in: STATUSES }
  validates :source_run_id, :criteria, :turn_start, :turn_limit, presence: true
  validate :text_within_limits

  # A review reads the selection saved on the collection it reviews instead of keeping its own copy.
  delegate :selected_ids, :as_of, :filters, :selection_truncated?, :source_incomplete?, to: :source_run

  # A review's records are always conversations.
  def resource
    'conversations'
  end

  # A step from a review starts from the conversations it matched so far, never from its collection's filters.
  def rebuilt?
    false
  end

  # The matched conversations, or every conversation it decided on, including those screened out.
  def record_ids(only_matched: true)
    raise ArgumentError, 'The review has not finished yet' unless finished?

    decided = only_matched ? findings.reviewed.where(matched: true) : findings.where(status: %i[reviewed screened_out])
    decided.order(:conversation_id).pluck(:conversation_id)
  end

  def left_this_turn
    turn_limit - processed_count
  end

  def remaining_ids
    selected_ids - findings.finished.pluck(:conversation_id)
  end

  def processed_count
    findings.finished.count
  end

  def summary
    counts = findings.group(:status).count
    selected = selected_ids.size
    processed = counts.values_at(*CopilotReviewFinding::FINISHED_STATUSES).sum(&:to_i)
    super.merge(filters: filters, question: question, selected: selected, processed: processed, remaining: selected - processed,
                screened_out: counts['screened_out'].to_i, reviewed: counts['reviewed'].to_i, matched: findings.where(matched: true).count,
                failed: counts['failed'].to_i, selection_truncated: selection_truncated?, source_incomplete: source_incomplete?)
  end

  private

  # The text the turn writes for the reviewer. question and reference may be left out, but text that is given must be a
  # nonempty string within its limit.
  def text_within_limits
    { criteria: 4000, question: 500, reference: 20_000 }.each do |name, limit|
      value = public_send(name)
      next if value.nil? || (value.is_a?(String) && value.present? && value.size <= limit)

      errors.add(name, "must be a nonempty string of at most #{limit} characters")
    end
  end
end
