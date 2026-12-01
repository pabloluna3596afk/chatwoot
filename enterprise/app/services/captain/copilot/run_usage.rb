# One quota unit per user turn, plus an explicitly approved heavy analytics charge.
# Shared lock order: turn -> child (if needed) -> account. The ledger locks
# receipts and funding rows under the account lock, serializing its writers.
# A caller holding a child lock must already hold the parent turn lock.
# Receipt changes and context changes commit together; a crash rolls both back.
class Captain::Copilot::RunUsage
  def initialize(run)
    @run = run
    @turn = run.turn
    @account = @turn.account
  end

  def reserve!(lease_token:)
    @turn.with_lease(lease_token) do
      @account.with_lock do
        ensure_enabled!
        next true if @turn.context['usage_state'] == 'reserved'
        raise ArgumentError, 'Turn usage is already closed' if @turn.context['usage_state'].present?

        reservation_id = SecureRandom.uuid
        unless @account.reserve_captain_ai_usage!(bucket: :copilot, reservation_id: reservation_id)
          raise Captain::Copilot::LimitExceededError, Llm::Entitlement.new(account: @account, feature: 'copilot').error_message(:usage_limit_reached)
        end

        metered = AiUsageReservation.exists?(reservation_id: reservation_id)
        @turn.update!(context: @turn.context.merge('reservation_id' => reservation_id, 'usage_group_id' => SecureRandom.uuid,
                                                   'usage_state' => 'reserved', 'usage_metered' => metered))
        true
      end
    end
  end

  # Own reservation authorizes continuation even when the available balance is 0.
  def ensure_can_continue!
    @turn.with_lock do
      ensure_enabled!
      raise Captain::Copilot::LimitExceededError, 'Turn has no active usage reservation' unless @turn.context['usage_state'] == 'reserved'

      if @turn.context.fetch('usage_metered')
        AiUsageReservation.joins(:account_plan_usage).find_by!(
          reservation_id: @turn.context.fetch('reservation_id'), bucket: 'copilot', released_at: nil,
          account_plan_usages: { account_id: @account.id }
        )
      end
    end
    true
  end

  def with_context(feature: 'copilot_workflows', &)
    ensure_can_continue!
    Llm::UsageContext.with(account: @account, feature: feature, reservation_id: @turn.context.fetch('reservation_id'),
                           usage_group_id: @turn.context.fetch('usage_group_id'),
                           context: { reservation_required: @turn.context.fetch('usage_metered'), required_gate: 'captain_integration' }, &)
  end

  # Persist in the same transaction as the first applied mutation. A later failed
  # summary must not refund a turn that already changed customer data.
  def mark_mutation_applied!(lease_token:)
    @turn.with_lock do
      @run.with_lease(lease_token) do
        ensure_can_continue!

        yield if block_given?
        @turn.update!(context: @turn.context.merge('mutation_applied' => true))
      end
    end
  end

  # The caller invokes finalize only alongside a useful final response. Passing
  # a block commits that response and its quota settlement in one transaction.
  def finalize!(lease_token:, &)
    close!(lease_token: lease_token, release: false, &)
  end

  def release!(lease_token:)
    close!(lease_token: lease_token, release: true)
  end

  # Recovery and stop also settle terminal turns after the worker lost its lease.
  # No new provider call or publication is allowed once the turn is terminal.
  def reconcile!
    @turn.with_lock do
      next false unless @turn.finished? && @turn.context['usage_state'] == 'reserved'

      release = !@turn.completed? && @turn.context['mutation_applied'] != true
      close_receipt!(release) if @turn.context.fetch('usage_metered')
      @turn.update!(context: @turn.context.merge('usage_state' => release ? 'released' : 'finalized'))
      true
    end
  end

  # The caller holds turn -> analytics run locks. The reservation, SQL result,
  # settlement and terminal hand-off commit together. Worker death rolls them all
  # back, leaving no additional receipt for terminal recovery to reclaim.
  def with_analytics_charge!
    raise ArgumentError, 'An approved analytics run is required' unless @run.is_a?(CopilotRun::Analytics) && @run.running?
    return @run.context['result'] if @run.context.key?('result')

    ensure_can_continue!
    @account.with_lock do
      reservation_id = SecureRandom.uuid
      unless @account.reserve_captain_ai_usage!(bucket: :copilot, reservation_id: reservation_id,
                                                units: Captain::Copilot::Aggregation::Attributes::EXTRA_UNITS)
        raise Captain::Copilot::LimitExceededError, Llm::Entitlement.new(account: @account, feature: 'copilot').error_message(:usage_limit_reached)
      end

      result = yield
      if AiUsageReservation.exists?(reservation_id: reservation_id)
        closed = @account.finish_captain_ai_usage!(bucket: :copilot, reservation_id: reservation_id)
        raise ActiveRecord::RecordNotFound, 'Analytics usage receipt is missing' unless closed
      end
      @run.update!(context: @run.context.merge('analytics_reservation_id' => reservation_id, 'analytics_usage_state' => 'finalized'))
      result
    end
  end

  private

  def ensure_enabled!
    @account.reload
    return if @account.feature_enabled?('captain_integration')

    message = Llm::Entitlement.new(account: @account, feature: 'copilot').error_message(:feature_disabled)
    raise Captain::Copilot::LimitExceededError, message
  end

  def close!(lease_token:, release:)
    @turn.with_lease(lease_token) do
      next false if %w[finalized released].include?(@turn.context['usage_state'])
      raise ArgumentError, 'Turn has no active usage reservation' unless @turn.context['usage_state'] == 'reserved'

      release &&= @turn.context['mutation_applied'] != true
      close_receipt!(release) if @turn.context.fetch('usage_metered')
      @turn.update!(context: @turn.context.merge('usage_state' => release ? 'released' : 'finalized'))
      yield if block_given?
      true
    end
  end

  def close_receipt!(release)
    method = release ? :release_captain_ai_usage! : :finish_captain_ai_usage!
    closed = @account.public_send(method, bucket: :copilot, reservation_id: @turn.context.fetch('reservation_id'))
    raise ActiveRecord::RecordNotFound, 'Turn usage receipt is missing or already released' unless closed
  end
end
