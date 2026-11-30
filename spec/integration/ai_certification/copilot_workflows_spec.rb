require 'rails_helper'

RSpec.describe 'Copilot workflow retirement certification', type: :request do
  let(:account) { create(:account) }
  let(:other_account) { create(:account) }
  let(:user) { create(:user, :administrator, account: account) }
  let(:assistant) { create(:captain_assistant, account: account) }
  let(:inbox) { create(:inbox, account: account) }
  let(:headers) { user.create_new_auth_token }
  let(:endpoint) { "/api/v1/accounts/#{account.id}/captain/copilot_threads" }
  let(:outputs) { [] }

  before do
    allow(RubyLLM).to receive(:chat).and_wrap_original do |original, **options|
      context = RubyLLM.context { |config| config.openai_api_key = 'test-key' }
      original.call(**options, context: context)
    end
    put_account_on_plan(account, captain_copilot_responses: 3)
    put_account_on_plan(other_account, captain_copilot_responses: 1)
    account.enable_features!('captain_integration')
    InstallationConfig.find_or_create_by!(name: 'CAPTAIN_OPEN_AI_API_KEY') { |config| config.value = 'test-key' }
    InstallationConfig.where(name: 'CAPTAIN_OPEN_AI_ENDPOINT').destroy_all
    Llm::Config.refresh!
    stub_request(:get, %r{www\.gravatar\.com/avatar/}).to_return(status: 404)
    stub_request(:post, %r{api\.openai\.com/v1/responses}).to_return do
      output = outputs.shift
      raise 'Unexpected provider call' unless output

      { status: 200, headers: { 'Content-Type' => 'application/json' }, body: provider_response(output.call).to_json }
    end
  end

  def provider_response(output)
    { id: "resp_#{SecureRandom.hex(4)}", object: 'response', created_at: Time.current.to_i, status: 'completed', model: 'gpt-6-luna',
      output: output,
      usage: { input_tokens: 4, output_tokens: 2, total_tokens: 6,
               input_tokens_details: { cached_tokens: 0 }, output_tokens_details: { reasoning_tokens: 0 } } }
  end

  def tool_response(name, **arguments)
    [{ type: 'function_call', id: "fc_#{name}", call_id: "call_#{name}", name: name, arguments: arguments.to_json }]
  end

  def text_response(value)
    [{ id: "msg_#{SecureRandom.hex(4)}", type: 'message', role: 'assistant', status: 'completed',
       content: [{ type: 'output_text', text: value.to_json, annotations: [] }] }]
  end

  def finish_review_batch(review)
    Captain::Copilot::ReviewJob.perform_now(review.id)
    review.reload.context.fetch('pending_ids').each do |id|
      evidence_id = Conversation.find(id).messages.incoming.first.id
      outputs << lambda {
        text_response(matched: true, needs_more_history: false, category: 'Billing',
                      reason: 'Customer asks about billing', evidence_message_ids: [evidence_id])
      }
      Captain::Copilot::ReviewConversationJob.perform_now(review.id, id, review.context.fetch('batch_token'))
    end
    Captain::Copilot::ReviewJob.perform_now(review.id)
  end

  # One scenario intentionally spans API, real jobs, SDK tools, saved transcripts and the quota ledger.
  # rubocop:disable RSpec/ExampleLength, RSpec/MultipleExpectations
  it 'certifies data, reports, review, approval, stop, continuation and a read-only MCP suggestion across two accounts' do
    stub_const('CopilotRun::CONVERSATIONS_PER_TURN', 1)
    allow(Captain::Copilot::ScreeningService).to receive(:available?).and_return(false)
    conversations = create_list(:conversation, 2, account: account, inbox: inbox)
    conversations.each { |record| create(:message, conversation: record, message_type: :incoming, content: 'Billing question') }
    foreign = create(:conversation, account: other_account)
    label = create(:label, account: account)
    expect([copilot_responses_used(account), copilot_responses_used(other_account)]).to eq([0, 0])
    outputs << -> { tool_response('get_data', resource: 'conversations', filters: { inbox_id: inbox.id }) }
    outputs << lambda {
      tool_response('get_report', by: 'range', metrics: ['conversations_count'],
                                  since: Time.zone.today.iso8601, until: Time.zone.today.iso8601)
    }
    outputs << -> { tool_response('review_conversations', collection_id: CopilotRun::Collection.sole.id, criteria: 'Billing questions') }
    post endpoint, params: { message: 'Review billing questions and label them after approval.', assistant_id: assistant.id },
                   headers: headers, as: :json
    expect(response).to have_http_status(:success)
    thread = account.copilot_threads.sole
    turn = thread.copilot_runs.where(type: 'CopilotRun::Turn').sole
    Captain::Copilot::TurnJob.perform_now(turn.id)
    expect(turn.reload).to be_awaiting_background_run
    expect(CopilotRun::Collection.sole.selected_ids).to match_array(conversations.map(&:id))
    expect(turn.tool_calls.find_by!(name: 'get_report')).to be_completed
    review = CopilotRun::Review.sole
    finish_review_batch(review)
    expect(review.reload.summary).to include(processed: 1, remaining: 1)
    outputs << -> { tool_response('act', saved_set_id: review.id, action: 'add_labels', arguments: { labels: [label.title] }) }
    Captain::Copilot::TurnJob.perform_now(turn.id)
    action = CopilotRun::Action.sole
    expect(action).to be_awaiting_approval
    expect(conversations.map { |record| record.reload.label_list }).to all(be_empty)
    post "/api/v1/accounts/#{other_account.id}/captain/copilot_runs/#{action.id}/approve", headers: headers, as: :json
    expect(response).not_to have_http_status(:success)
    post "/api/v1/accounts/#{account.id}/captain/copilot_runs/#{action.id}/approve", headers: headers, as: :json
    expect(response).to have_http_status(:success)
    2.times { Captain::Copilot::ActionJob.perform_now(action.id) }
    expect(action.reload.action_items.sole).to have_attributes(status: 'applied', attempts: 1)
    expect(Conversation.find(action.target_ids.sole).label_list).to include(label.title)
    post "#{endpoint}/#{thread.id}/stop", headers: headers, as: :json
    expect(response).to have_http_status(:ok)
    expect(turn.reload.context).to include('usage_state' => 'finalized', 'mutation_applied' => true)
    expect([copilot_responses_used(account), copilot_responses_used(other_account)]).to eq([1, 0])

    outputs << -> { tool_response('continue_review', review_id: review.id) }
    post "#{endpoint}/#{thread.id}/copilot_messages", params: { message: 'Continue reviewing the remaining conversations.' },
                                                      headers: headers, as: :json
    expect(response).to have_http_status(:success)
    continuation = thread.copilot_runs.where(type: 'CopilotRun::Turn').order(:id).last
    Captain::Copilot::TurnJob.perform_now(continuation.id)
    finish_review_batch(review.reload)
    outputs << -> { text_response(content: 'Review finished.', reply_suggestion: false) }
    Captain::Copilot::TurnJob.perform_now(continuation.id)
    expect(continuation.reload).to be_completed
    expect(review.reload.findings.reviewed.count).to eq(2)
    expect(continuation.transcript.fetch('messages')).to be_present
    expect([copilot_responses_used(account), copilot_responses_used(other_account)]).to eq([2, 0])

    server = Captain::McpServer.create!(account: account, assistant: assistant, name: 'Certification', url: 'https://mcp.example.com/mcp')
    fake = FakeMcpServer.new
    fake.tools = [true, false].map do |read_only|
      { name: read_only ? 'lookup' : 'refund', inputSchema: { type: 'object', properties: {} }, annotations: { readOnlyHint: read_only } }
    end
    allow(SsrfFilter::DEFAULT_RESOLVER).to receive(:call).and_return([IPAddr.new('93.184.216.34')])
    stub_request(:any, server.url).to_rack(fake)
    definitions = Captain::Mcp::Connection.new(server).tool_definitions.index_by { |definition| definition['name'] }
    server.sync_tools(definitions.transform_values { {} }, definitions)
    engine = instance_double(Agents::AgentRunner)
    allow(engine).to receive(:on_tool_complete).and_return(engine)
    allow(Agents::Runner).to receive(:with_agents) do |*agents|
      allow(engine).to receive(:run) do |_input, context:, **_options|
        Llm::UsageContext.record_operation(model: 'gpt-6-luna', provider: 'openai', status: 'ok')
        tools = agents.sole.tools.grep(Captain::Tools::McpTool)
        expect(tools.map(&:name)).to eq([server.tools.find_by!(name: 'lookup').captain_name])
        expect(tools.sole.perform(Struct.new(:state).new(context[:state]))).to eq('Called lookup')
        instance_double(Agents::RunResult, error: nil, context: context,
                                           output: { 'response_parts' => [{ 'text' => 'Billing reply.', 'citation_indexes' => [] }] })
      end
      engine
    end
    create(:inbox_member, user: user, inbox: inbox)
    post endpoint, params: { message: 'Suggest a reply.', assistant_id: assistant.id,
                             conversation_id: conversations.first.display_id, request_type: 'reply_suggestion' }, headers: headers, as: :json
    expect(response).to have_http_status(:success)
    suggestion_thread = account.copilot_threads.order(:id).last
    Captain::Copilot::ReplySuggestionJob.perform_now(assistant: assistant, user_id: user.id, copilot_thread_id: suggestion_thread.id,
                                                     conversation_id: conversations.first.display_id)
    expect(suggestion_thread.copilot_messages.assistant.last.message).to include('reply_suggestion' => true)
    expect([copilot_responses_used(account), copilot_responses_used(other_account)]).to eq([3, 0])
    expect(foreign.reload.label_list).to be_empty
    expect(AiUsageReservation.where(released_at: nil)).to be_empty
    expect(AiUsageEvent.where(account: other_account)).to be_empty
    expect(AiUsageEvent.where(account: account).distinct.pluck(:feature)).to include('copilot_workflows', 'copilot_review',
                                                                                     'copilot_reply_suggestion')
    expect(outputs).to be_empty
  end
  # rubocop:enable RSpec/ExampleLength, RSpec/MultipleExpectations

  balances = [0, 1, :unlimited]
  %w[free paid exception no_plan].each do |plan_kind|
    balances.each do |balance|
      it "certifies #{plan_kind} API admission and both account balances with #{balance} credits" do
        if plan_kind == 'no_plan'
          account.update_columns(plan_id: nil, plan_started_at: nil) # rubocop:disable Rails/SkipsModelValidations
        else
          plan = put_account_on_plan(account, slug: "#{plan_kind}-#{SecureRandom.hex(4)}", price_monthly: plan_kind == 'paid' ? 20 : 0,
                                              captain_copilot_responses: balance == :unlimited ? 0 : balance,
                                              limits: balance == :unlimited ? { 'captain_copilot_responses' => nil } : {})
          if plan_kind == 'exception'
            plan.update!(feature_keys: ['captain_tasks'])
            account.disable_features!('captain_integration')
            AccountFeatureOverride.create!(account: account, created_by: user, feature_key: 'captain_integration', enabled: true,
                                           reason: 'Certification')
            expect(account.reload.feature_source('captain_integration')).to eq(:override_on)
          end
        end
        account.enable_features!('captain_integration') unless plan_kind == 'exception'
        outputs << -> { text_response(content: 'A useful answer.', reply_suggestion: false) }
        expect([copilot_responses_used(account), copilot_responses_used(other_account)]).to eq([0, 0])
        post endpoint, params: { message: 'Help me.', assistant_id: assistant.id }, headers: headers, as: :json
        allowed = balance != 0 || plan_kind == 'no_plan'
        expect(response).to have_http_status(allowed ? :success : :too_many_requests)
        if allowed
          turn = account.copilot_threads.sole.copilot_runs.where(type: 'CopilotRun::Turn').sole
          Captain::Copilot::TurnJob.perform_now(turn.id)
          answer = turn.copilot_thread.copilot_messages.assistant.last.message['content']
          expect([turn.reload.status, answer]).to eq(['completed', 'A useful answer.'])
        end
        expect([copilot_responses_used(account), copilot_responses_used(other_account)])
          .to eq([allowed && plan_kind != 'no_plan' ? 1 : 0, 0])
        expect(AiUsageEvent.where(account: other_account)).to be_empty
        expect(AiUsageReservation.where(released_at: nil)).to be_empty
      end
    end
  end
end
