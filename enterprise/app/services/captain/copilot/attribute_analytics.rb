class Captain::Copilot::AttributeAnalytics
  def initialize(run, tool_call:, token:)
    @run = run
    @tool_call = tool_call
    @token = token
  end

  def create(query)
    return @tool_call.background_run.summary if @tool_call.reload.background_run

    query = query.merge('as_of' => Time.current.iso8601(6))
    aggregate(query) do |aggregation|
      if aggregation.heavy_attributes?
        @run.with_lease(@token) { request_approval(query, aggregation.attribute_query_summary).summary }
      else
        { aggregate: aggregation.calculate_attributes, selection: query.except('aggregate'),
          predicates: query.fetch('aggregate').fetch('predicates', []) }
      end
    end
  end

  # Rebuild the authorized relation and all typed definitions at execution time.
  # The persisted query is the only source of execution arguments after approval.
  def execute(query)
    aggregate(query) do |aggregation|
      { aggregate: aggregation.calculate_attributes, selection: query.except('aggregate'),
        predicates: query.fetch('aggregate').fetch('predicates', []) }
    end
  end

  private

  def aggregate(query)
    resource = Captain::Copilot::Resources.build(query.fetch('resource'), account: @run.account, user: @run.user)
    relation = resource.scope
    aggregation = Captain::Copilot::Aggregation.new(resource, relation, time_zone: @run.account.reporting_timezone.presence || 'UTC',
                                                                       date_field: 'created_at')
    aggregation.with_attribute_timeout do
      filters = query.fetch('filters')
      raise ArgumentError, 'filters must be an object' unless filters.is_a?(Hash)
      if filters.keys.intersect?(%w[since before last_days]) && !filters.key?('date_field')
        raise ArgumentError, 'Choose an explicit date_field for an attribute date range; ask the agent if ambiguous'
      end
      if filters.keys.intersect?(%w[newest sample oldest_first])
        raise ArgumentError, 'Attribute analytics requires a complete selection; narrow it with predicates or dates'
      end
      source = @run.copilot_thread.saved_set(query['from']) if query['from']
      excluded = @run.copilot_thread.saved_set(query['exclude_from']) if query['exclude_from']
      normalized = resource.normalize(filters, source: source)
      relation = resource.matching(normalized, as_of: Time.iso8601(query.fetch('as_of')), source: source, excluded: excluded)
      relation = relation.where(resource.class::MODEL.arel_table[:created_at].lteq(Time.iso8601(query.fetch('as_of'))))
      aggregation.prepare_attribute_relation(relation, query.fetch('aggregate'))
      yield aggregation
    end
  end

  def request_approval(query, summary)
    return @tool_call.reload.background_run if @tool_call.background_run

    approval_run = CopilotRun::Analytics.create!(copilot_thread: @run.copilot_thread, account: @run.account, user: @run.user,
                                                copilot_tool_call: @tool_call, status: :awaiting_approval, context: { query: query })
    approval = {
      status: 'awaiting_approval', action: 'attribute_analytics', summary: 'ATTRIBUTE_ANALYTICS', count: 1, targets: [],
      values: { units: Captain::Copilot::Aggregation::Attributes::EXTRA_UNITS, resource: query.fetch('resource'), attribute: summary[:attribute] },
      query_summary: summary.merge(filters: approval_filters(query), from: query['from'], exclude_from: query['exclude_from'], as_of: query['as_of']),
      expires_at: (approval_run.created_at + CopilotRun::Action::APPROVAL_TTL).to_i
    }
    card = @run.copilot_thread.copilot_messages.create!(message_type: :assistant_approval,
                                                      message: { run_id: approval_run.id, approval: approval })
    approval_run.update!(context: approval_run.context.merge('approval_message_id' => card.id))
    Captain::Copilot::ApprovalExpiryJob.set(wait: CopilotRun::Action::APPROVAL_TTL).perform_later(approval_run.id)
    approval_run
  end

  def approval_filters(query)
    selector = Captain::Copilot::Resources.build(query.fetch('resource'), account: @run.account, user: @run.user)
    filters = query.fetch('filters').map { |key, value| "#{key.humanize}: #{value}" }
    query.fetch('aggregate').fetch('predicates', []).each do |predicate|
      definition = selector.attribute_definitions.find(predicate.fetch('definition_id'))
      filters << "#{definition.attribute_display_name}: #{predicate.fetch('operator').humanize} #{predicate['value']}".strip
    end
    filters
  end
end
