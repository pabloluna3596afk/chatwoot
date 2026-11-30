require 'rails_helper'

RSpec.describe Captain::Copilot::TurnService do
  let(:account) { create(:account) }
  let(:user) { create(:user, account: account, role: :administrator) }
  let(:thread) { create(:captain_copilot_thread, account: account, user: user) }
  let(:message) { create(:captain_copilot_message, copilot_thread: thread, message: { content: 'Help me' }) }
  let(:run) { CopilotRun::Turn.create!(account: account, user: user, copilot_thread: thread, copilot_message: message) }
  let(:token) { run.claim }
  let(:service) { described_class.new(run, token) }
  let(:answer) { { content: 'A useful answer', reply_suggestion: false }.to_json }
  let(:provider_body) do
    { id: 'resp_turn', object: 'response', created_at: Time.current.to_i, status: 'completed', model: 'gpt-6-luna',
      output: [{ id: 'msg_turn', type: 'message', role: 'assistant', status: 'completed',
                 content: [{ type: 'output_text', text: answer, annotations: [] }] }],
      usage: { input_tokens: 4, output_tokens: 2, total_tokens: 6,
               input_tokens_details: { cached_tokens: 0 }, output_tokens_details: { reasoning_tokens: 0 } } }.to_json
  end

  before do
    account.enable_features!('captain_integration')
    put_account_on_plan(account, captain_copilot_responses: 1)
    InstallationConfig.find_or_create_by!(name: 'CAPTAIN_OPEN_AI_API_KEY') { |config| config.value = 'test-key' }
    InstallationConfig.where(name: 'CAPTAIN_OPEN_AI_ENDPOINT').destroy_all
    Llm::Config.refresh!
  end

  it 'reserves before the real SDK request, persists the transcript and settles one useful answer' do
    request = stub_request(:post, %r{api\.openai\.com/v1/responses}).to_return do
      expect(run.reload.context['usage_state']).to eq('reserved')
      expect(account.reload.copilot_responses_available?).to be(false)
      { status: 200, body: provider_body, headers: { 'Content-Type' => 'application/json' } }
    end

    service.generate_response

    expect(request).to have_been_requested.once
    expect(run.reload).to have_attributes(status: 'completed', context: include('usage_state' => 'finalized'),
                                          transcript: include('messages' => be_present))
    expect(thread.copilot_messages.assistant.last.message).to include('content' => 'A useful answer', 'run_id' => run.id)
    expect(account.current_usage_period.copilot_responses_consumed).to eq(1)
    expect(AiUsageEvent.where(account: account, feature: 'copilot_workflows', status: 'ok').count).to eq(1)
  end

  it 'rejects publication after stop during inference and refunds exactly once' do
    stub_request(:post, %r{api\.openai\.com/v1/responses}).to_return do
      CopilotThread.find(thread.id).stop
      { status: 200, body: provider_body, headers: { 'Content-Type' => 'application/json' } }
    end

    expect { service.generate_response }.to(raise_error { |error| expect(error.class.name).to eq('Captain::Copilot::LeaseLostError') })

    expect(run.reload).to be_incomplete
    expect(run.context['usage_state']).to eq('released')
    expect(thread.copilot_messages.assistant).to be_empty
    thread.stop
    expect(account.current_usage_period.copilot_responses_consumed).to eq(0)
  end

  it 'executes a read tool through the SDK loop without reserving a second credit' do
    tool_body = JSON.parse(provider_body).merge(
      'output' => [{ 'type' => 'function_call', 'id' => 'fc_labels', 'call_id' => 'call_labels',
                     'name' => 'list_labels', 'arguments' => '{}' }]
    )
    request = stub_request(:post, %r{api\.openai\.com/v1/responses})
              .with { |req| req.body.exclude?('evidence_message_ids') }
              .to_return(status: 200, body: tool_body.to_json, headers: { 'Content-Type' => 'application/json' })
              .then.to_return(status: 200, body: provider_body, headers: { 'Content-Type' => 'application/json' })

    service.generate_response

    expect(request).to have_been_requested.twice
    expect(run.reload).to be_completed
    expect(run.tool_calls.sole).to have_attributes(name: 'list_labels', status: 'completed')
    expect(thread.copilot_messages.assistant_thinking.sole.message['status']).to eq('completed')
    expect(account.current_usage_period.copilot_responses_consumed).to eq(1)
  end

  it 'registers only implemented read and approval tools in its prompt' do
    tools = service.instance_variable_get(:@tools).map(&:name)
    prompt = service.instance_variable_get(:@messages).first.fetch(:content)

    expect(tools).to include('get_conversation', 'get_data', 'display')
    expect(tools).to include('review_conversations', 'continue_review', 'get_report', 'get_account_directory')
    expect(tools).to include('act')
    expect(Captain::Copilot::Actions.all.map { |action| action::NAME }).to contain_exactly(
      'add_labels', 'assign_agent', 'assign_team', 'set_status', 'set_priority', 'add_private_note', 'add_participants', 'mute', 'unmute',
      'set_custom_attributes', 'set_contact_attributes', 'apply_sla', 'add_contact_labels', 'block_contacts', 'unblock_contacts', 'add_contact_note',
      'send_reply'
    )
    tools.each { |name| expect(prompt).to include("- #{name}:") }
  end

  it 'does not offer legacy proposals after all equivalent workflow actions exist' do
    expect(service.instance_variable_get(:@tools).map(&:name)).not_to include('propose_action')
    expect(service.instance_variable_get(:@messages).first.fetch(:content)).not_to include('propose_action')
    expect(Captain::Copilot::ActionRegistry.all.map(&:action_name)).to contain_exactly('add_label', 'assignment', 'private_note')
  end

  it 'saves completed and failed tool steps without leaving a running spinner' do
    service.send(:start_tool_call, RubyLLM::ToolCall.new(id: 'one', name: 'list_labels', arguments: {}))
    service.send(:finish_tool_call, { labels: [] })
    service.send(:start_tool_call, RubyLLM::ToolCall.new(id: 'two', name: 'get_contact', arguments: { contact_id: 1 }))
    service.send(:finish_tool_call, { error: 'Not found' })

    expect(thread.copilot_messages.assistant_thinking.order(:id).map { |step| step.message['status'] }).to eq(%w[completed failed])
  end

  it 'does not call the provider before a queued stop' do
    service
    thread.stop
    expect(WebMock).not_to have_requested(:post, /api\.openai\.com/)
    expect { service.generate_response }.to(raise_error { |error| expect(error.class.name).to eq('Captain::Copilot::LeaseLostError') })
  end

  # The SDK lifecycle verifies the receipt, provider calls and durable hand-off together.
  # rubocop:disable RSpec/MultipleExpectations
  it 'parks and resumes a real SDK tool call, sharing the last credit with its reviewer' do
    conversation = create(:conversation, account: account)
    evidence = create(:message, conversation: conversation, message_type: :incoming, content: 'Where is my invoice?')
    collection = CopilotRun::Collection.create!(account: account, user: user, copilot_thread: thread, status: :completed,
                                                context: { resource: 'conversations', selected_ids: [conversation.id], filters: {},
                                                           as_of: 1.minute.from_now.iso8601 })
    tool_body = JSON.parse(provider_body).merge(
      'output' => [{ 'type' => 'function_call', 'id' => 'fc_review', 'call_id' => 'call_review', 'name' => 'review_conversations',
                     'arguments' => { collection_id: collection.id, criteria: 'Asks about billing', question: 'Billing?' }.to_json }]
    )
    request = stub_request(:post, %r{api\.openai\.com/v1/responses})
              .with { |req| req.body.exclude?('evidence_message_ids') }
              .to_return(status: 200, body: tool_body.to_json, headers: { 'Content-Type' => 'application/json' })
              .then.to_return(status: 200, body: provider_body, headers: { 'Content-Type' => 'application/json' })
    verdict = { matched: true, needs_more_history: false, category: 'Billing', reason: 'Asks for an invoice',
                evidence_message_ids: [evidence.id] }
    review_body = JSON.parse(provider_body)
    review_body['output'][0]['content'][0]['text'] = verdict.to_json
    reviewer = stub_request(:post, %r{api\.openai\.com/v1/responses})
    reviewer.with { |req| req.body.include?('evidence_message_ids') }
    reviewer.to_return(status: 200, body: review_body.to_json, headers: { 'Content-Type' => 'application/json' })
    allow(Captain::Copilot::ScreeningService).to receive(:available?).and_return(false)

    service.generate_response
    expect(run.reload).to be_awaiting_background_run
    receipt = run.context.fetch('reservation_id')
    expect(AiUsageReservation.exists?(reservation_id: receipt)).to be(true)
    review = run.tool_calls.find_by!(call_id: 'call_review').background_run
    Captain::Copilot::ReviewJob.perform_now(review.id)
    2.times { Captain::Copilot::ReviewConversationJob.perform_now(review.id, conversation.id, review.reload.context['batch_token']) }
    expect do
      2.times { Captain::Copilot::ReviewJob.perform_now(review.id) }
    end.to have_enqueued_job(Captain::Copilot::TurnJob).with(run.id).exactly(:once)
    expect(run.reload).to be_queued
    described_class.new(run, run.claim).generate_response

    expect(run.reload).to be_completed
    expect(run.context['usage_state']).to eq('finalized')
    expect(request).to have_been_requested.twice
    expect(reviewer).to have_been_requested.once
    expect(review.findings.reviewed.count).to eq(1)
    expect(account.current_usage_period.copilot_responses_consumed).to eq(1)
    events = AiUsageEvent.where(account: account)
    expect(events.pluck(:feature)).to contain_exactly('copilot_workflows', 'copilot_review', 'copilot_workflows')
    expect(events.distinct.pluck(:usage_group_id)).to eq([run.context.fetch('usage_group_id')])
    expect(events.distinct.pluck(:bucket)).to eq(['copilot'])
  end
  # rubocop:enable RSpec/MultipleExpectations

  describe 'product guide registration' do
    it 'excludes the tool when its source is empty' do
      with_modified_env COPILOT_PRODUCT_GUIDE_URL: '' do
        expect(service.instance_variable_get(:@tools).map(&:name)).not_to include('search_product_guide')
      end
    end

    it 'includes only the configured guide without changing account data tools' do
      with_modified_env COPILOT_PRODUCT_GUIDE_URL: 'https://guide.example.com/hc/help-center/es_EC' do
        names = service.instance_variable_get(:@tools).map(&:name)
        expect(names).to include('search_product_guide', 'get_data', 'act')
        expect(service.send(:system_message)[:content]).to include('call search_product_guide first', 'not a catalog')
      end
    end
  end
end
