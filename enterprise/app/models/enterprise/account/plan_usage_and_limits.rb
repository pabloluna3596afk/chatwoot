module Enterprise::Account::PlanUsageAndLimits # rubocop:disable Metrics/ModuleLength
  CAPTAIN_RESPONSES = 'captain_responses'.freeze
  CAPTAIN_DOCUMENTS = 'captain_documents'.freeze
  AI_USAGE_RESERVATION_RETENTION = 30.days

  def usage_limits
    {
      agents: agent_limits.to_i,
      inboxes: inbox_limits.to_i,
      captain: {
        documents: get_captain_limits(:documents),
        responses: get_captain_limits(:responses),
        copilot: get_captain_limits(:copilot),
        internal: get_captain_limits(:internal),
        storage: get_captain_limits(:storage)
      }
    }
  end

  # Called once per Captain-generated reply (see AccountPlanUsage /
  # Account#current_usage_period for the period/anchor mechanics). No-ops for
  # an account with no plan — nothing to meter, usage_limits already falls
  # back to ChatwootApp.max_limit for those.
  def increment_response_usage(source: :customer)
    shared_response_pool = source == :copilot && copilot_limit.nil?
    limit = source == :copilot && !shared_response_pool ? copilot_limit : captain_monthly_limit[:responses]
    current_usage_period&.increment_responses!(source: source, shared_response_pool: shared_response_pool, warning_limit: limit)
  end

  def reserve_captain_ai_usage!(bucket:, reservation_id: SecureRandom.uuid, units: 1)
    raise ArgumentError, 'units must be a positive integer' unless units.is_a?(Integer) && units.positive?

    return true unless current_period_window
    return true if bucket == :internal && internal_limit.nil?

    with_lock { reserve_captain_ai_usage_in_current_period!(bucket, reservation_id, units) }
  end

  # Finish a successful reservation without refunding it. Successful receipts
  # are consumed so the table holds only in-flight calls and failed-attempt
  # markers for the active billing period.
  def finish_captain_ai_usage!(bucket:, reservation_id:)
    close_captain_ai_usage_reservation(bucket: bucket, reservation_id: reservation_id, release: false)
  end

  # A reservation may be released after a provider failure. The durable receipt
  # makes this safe to call from ensure/retry paths: only the matching account,
  # bucket and reservation can decrement a counter, and only once.
  def release_captain_ai_usage!(bucket:, reservation_id:)
    close_captain_ai_usage_reservation(bucket: bucket, reservation_id: reservation_id, release: true)
  end

  def close_captain_ai_usage_reservation(bucket:, reservation_id:, release:)
    with_lock do
      reservation = AiUsageReservation.joins(:account_plan_usage)
                                      .where(account_plan_usages: { account_id: id })
                                      .find_by(reservation_id: reservation_id, bucket: bucket)
      return false unless reservation

      reservation.with_lock do
        return false if reservation.released_at

        reservation.refund! if release
        if release
          reservation.update!(released_at: Time.current)
        else
          reservation.destroy!
        end
      end
    end
    true
  end

  def copilot_responses_available?
    return usage_limits.dig(:captain, :copilot, :current_available).to_i.positive? if copilot_limit

    limits = usage_limits.dig(:captain, :responses)
    captain_available_with_extras(limits[:total_count], limits[:consumed], extra_available(:copilot)).positive?
  end

  # Force-closes the open usage period and reanchors it to now. Historically
  # only called from the Chatwoot Cloud Stripe webhook on subscription
  # renewal; reused for that here via the same reanchor Account uses when an
  # account's plan changes, so both paths can't collide on the same
  # (account_id, period_start) unique index.
  def reset_response_usage
    restart_usage_period
  end

  def update_document_usage
    return unless current_usage_period

    # Update document count
    current_usage_period.set_documents_consumed!(captain_documents.count)

    # Update storage consumption (sum of all document sizes)
    # Since we can't call a Ruby method directly in SQL, we need to calculate it differently
    # Let's load the documents and sum their effective sizes
    total_storage_bytes = captain_documents.reload.to_a.sum(&:effective_size_bytes)
    current_usage_period.set_storage_consumed!(total_storage_bytes)
  end

  def email_transcript_enabled?
    return current_billing_plan.present? if shopify_billing?

    default_plan = InstallationConfig.find_by(name: 'CHATWOOT_CLOUD_PLANS')&.value&.first
    return true if default_plan.blank?

    plan_name.present? && plan_name != default_plan['name']
  end

  def email_rate_limit
    account_limit || plan_email_limit || global_limit || default_limit
  end

  def subscribed_features
    return current_billing_plan&.fetch('features', []) || [] if shopify_billing?

    plan_features = InstallationConfig.find_by(name: 'CHATWOOT_CLOUD_PLAN_FEATURES')&.value
    return [] if plan_features.blank?

    plan_features[plan_name]
  end

  def captain_monthly_limit
    default_limits = default_captain_limits

    {
      documents: self[:limits][CAPTAIN_DOCUMENTS] || default_limits['documents'],
      responses: self[:limits][CAPTAIN_RESPONSES] || default_limits['responses'],
      copilot: copilot_limit,
      internal: self[:limits]['captain_internal'] || plan_limit(:captain_internal_calls),
      storage: self[:limits]['captain_storage'] || default_limits['storage']
    }.with_indifferent_access
  end

  private

  # `total_count` always reflects the LIVE plan/override configuration (an
  # open period isn't a frozen snapshot); only closed historical periods keep
  # their own limit_responses/limit_documents snapshot for reporting.
  # `consumed` comes from the current usage period, not custom_attributes.
  def get_captain_limits(type)
    configured_limit = captain_monthly_limit[type.to_s]
    total_count = configured_limit&.to_i
    usage = current_usage_period
    consumed = captain_usage_consumed(type, usage)
    consumed = 0 if consumed.negative?

    extra_bucket = { responses: :captain_responses, copilot: :copilot, internal: :internal }[type]
    extra = extra_bucket ? extra_available(extra_bucket) : 0
    available = captain_available_with_extras(total_count, consumed, extra)

    {
      total_count: total_count,
      extra_available: extra,
      current_available: available,
      consumed: consumed
    }
  end

  def captain_available_with_extras(total_count, consumed, extra)
    return ChatwootApp.max_limit unless total_count

    available = (total_count - consumed).clamp(0, total_count)
    return available if plan.nil? || total_count >= ChatwootApp.max_limit

    available + extra
  end

  def captain_usage_consumed(type, usage)
    return 0 unless usage
    return captain_documents.reload.to_a.sum(&:effective_size_bytes) if type == :storage
    return usage.responses_consumed + (copilot_limit.nil? ? usage.copilot_responses_consumed : 0) if type == :responses

    counter = { documents: :documents_consumed, copilot: :copilot_responses_consumed, internal: :internal_calls_consumed }
    usage.public_send(counter.fetch(type, :responses_consumed))
  end

  def ai_usage_reservation_limit(bucket, usage)
    return [captain_monthly_limit[:responses].to_i, captain_usage_consumed(:responses, usage)] if bucket == :copilot && copilot_limit.nil?
    return [captain_monthly_limit[:responses], captain_usage_consumed(:responses, usage)] if bucket == :captain_responses

    limit_key = bucket == :copilot ? :copilot : :internal
    limits = usage_limits[:captain]
    [limits.dig(limit_key, :total_count), limits.dig(limit_key, :consumed).to_i]
  end

  def reserve_captain_ai_usage_in_current_period!(bucket, reservation_id, units)
    cleanup_ai_usage_reservations
    reservation = AiUsageReservation.joins(:account_plan_usage)
                                    .find_by(reservation_id: reservation_id, account_plan_usages: { account_id: id })
    return reservation.matches?(bucket, units) if reservation

    usage = current_usage_period
    limit, consumed = ai_usage_reservation_limit(bucket, usage)
    plan_units = limit ? (limit - consumed).clamp(0, units) : units
    extra_units = units - plan_units
    allocations = reserve_extra_units!(bucket, extra_units)
    return false unless allocations

    usage.ai_usage_reservations.create!(reservation_id: reservation_id, bucket: bucket, units: units,
                                        plan_units: plan_units, extra_allocations: allocations)
    if plan_units.positive?
      usage.reserve_ai_call!(bucket: bucket, units: plan_units, shared_response_pool: bucket == :copilot && copilot_limit.nil?, limit: limit)
    end
    true
  end

  def reserve_extra_units!(bucket, units)
    return {} if units.zero?

    balances = account_extra_balances.available.where(bucket: bucket).expiring_first.lock.to_a
    return if balances.sum(&:units_remaining) < units

    allocate_extra_units!(balances, units)
  end

  def allocate_extra_units!(balances, units)
    balances.each_with_object({}) do |balance, allocations|
      break allocations if units.zero?

      taken = [balance.units_remaining, units].min
      balance.update!(units_remaining: balance.units_remaining - taken)
      allocations[balance.id.to_s] = taken
      units -= taken
    end
  end

  def cleanup_ai_usage_reservations
    reservations = AiUsageReservation.joins(:account_plan_usage).where(account_plan_usages: { account_id: id })
    reservations.where(extra_allocations: {}).where.not(released_at: nil).where.not(account_plan_usages: { closed_at: nil }).delete_all
    reservations.where(released_at: ...AI_USAGE_RESERVATION_RETENTION.ago).delete_all
  end

  def copilot_limit
    return ChatwootApp.max_limit if plan&.unlimited_limit?(:captain_copilot_responses)

    self[:limits]['captain_copilot'] || plan_limit(:captain_copilot_responses)
  end

  def internal_limit
    return ChatwootApp.max_limit if plan&.unlimited_limit?(:captain_internal_calls)

    self[:limits]['captain_internal'] || plan_limit(:captain_internal_calls)
  end

  def plan_email_limit
    configured_limit = configured_plan_email_limit
    return configured_limit if configured_limit

    return shopify_plan_limits.fetch('emails', 0) if shopify_billing?

    base_limit = plan_base_email_limit
    return nil if base_limit.nil?
    return base_limit if free_plan?

    base_limit * [agent_limits.to_i, 1].max
  end

  def plan_base_email_limit
    config = InstallationConfig.find_by(name: 'ACCOUNT_EMAILS_PLAN_LIMITS')&.value
    return nil if config.blank? || plan_name.blank?

    parsed = config.is_a?(String) ? JSON.parse(config) : config
    parsed[plan_name.downcase]&.to_i
  rescue StandardError
    nil
  end

  def configured_plan_email_limit
    return if plan.blank?
    return ChatwootApp.max_limit if plan.unlimited_limit?(:max_emails_per_day)

    value = plan_limit(:max_emails_per_day)
    value if value.to_i.positive?
  end

  def free_plan?
    return false if shopify_billing?

    default_plan = InstallationConfig.find_by(name: 'CHATWOOT_CLOUD_PLANS')&.value&.first
    default_plan.present? && plan_name&.downcase == default_plan['name']&.downcase
  end

  def default_captain_limits
    return shopify_captain_limits if shopify_billing?

    max_limits = {
      documents: ChatwootApp.max_limit,
      responses: ChatwootApp.max_limit,
      storage: ChatwootApp.max_limit.megabytes
    }.with_indifferent_access

    # No ChatHub plan assigned yet — don't block the account, fall back to max usage.
    return max_limits if plan.blank?

    {
      documents: plan_limit(:max_documents),
      responses: plan_limit(:monthly_messages),
      storage: plan_limit(:storage_mb)&.megabytes
    }.with_indifferent_access
  end

  def shopify_captain_limits
    {
      documents: shopify_plan_limits.fetch('captain_documents', 0),
      responses: shopify_plan_limits.fetch('captain_responses', 0)
    }.with_indifferent_access
  end

  def plan_name
    plan&.slug
  end

  def agent_limits
    return ChatwootApp.max_limit if !shopify_billing? && plan&.unlimited_limit?(:max_human_agents)

    subscribed_quantity = custom_attributes['subscribed_quantity'] unless shopify_billing?
    return subscribed_quantity if subscribed_quantity.present?

    get_limits(:agents, plan_value: plan_limit(:max_human_agents))
  end

  def inbox_limits
    return ChatwootApp.max_limit if !shopify_billing? && plan&.unlimited_limit?(:max_inboxes)

    get_limits(:inboxes, plan_value: plan_limit(:max_inboxes))
  end

  def get_limits(limit_name, plan_value: nil)
    return self[:limits][limit_name.to_s] if self[:limits][limit_name.to_s].present?
    return shopify_plan_limits.fetch(limit_name.to_s, 0) if shopify_billing?

    return plan_value if plan_value.present?

    config_name = "ACCOUNT_#{limit_name.to_s.upcase}_LIMIT"
    return GlobalConfig.get(config_name)[config_name] if GlobalConfig.get(config_name)[config_name].present?

    ChatwootApp.max_limit
  end

  def shopify_billing?
    billing_provider == 'shopify'
  end

  def current_billing_plan
    Enterprise::Billing::PlanConfiguration.current_plan(self)
  end

  def shopify_plan_limits
    current_billing_plan&.fetch('limits', {}) || {}
  end

  # Atomic jsonb_set to avoid clobbering concurrent writes to other custom_attributes keys.
  # Goes through Account relation (rather than raw connection) so shard routing is respected.
  # rubocop:disable Rails/SkipsModelValidations
  def update_custom_attribute(key, value)
    Account.where(id: id).update_all([
                                       "custom_attributes = jsonb_set(COALESCE(custom_attributes, '{}'), ARRAY[:key], :value::jsonb)",
                                       { key: key, value: value.to_json }
                                     ])
    custom_attributes[key] = value
  end

  def increment_custom_attribute(key)
    Account.where(id: id).update_all([
                                       "custom_attributes = jsonb_set(COALESCE(custom_attributes, '{}'), ARRAY[:key], " \
                                       '(COALESCE((custom_attributes ->> :key)::int, 0) + 1)::text::jsonb)',
                                       { key: key }
                                     ])
    custom_attributes[key] = custom_attributes[key].to_i + 1
  end

  # rubocop:enable Rails/SkipsModelValidations

  def validate_limit_keys
    errors.add(:limits, ': Invalid data') unless self[:limits].is_a? Hash
    self[:limits] = {} if self[:limits].blank?

    limit_schema = {
      'type' => 'object',
      'properties' => {
        'inboxes' => { 'type': 'number' },
        'agents' => { 'type': 'number' },
        'captain_responses' => { 'type': 'number' },
        'captain_documents' => { 'type': 'number' },
        'emails' => { 'type': 'number' },
        'captain_storage' => { 'type': 'number' },
        'captain_copilot' => { 'type': 'number' },
        'captain_internal' => { 'type': 'number' }
      },
      'required' => [],
      'additionalProperties' => false
    }

    errors.add(:limits, ': Invalid data') unless JSONSchemer.schema(limit_schema).valid?(self[:limits])
  end
end
