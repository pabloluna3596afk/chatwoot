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
              .to_return(status: 200, body: tool_body.to_json, headers: { 'Content-Type' => 'application/json' })
              .then.to_return(status: 200, body: provider_body, headers: { 'Content-Type' => 'application/json' })

    service.generate_response

    expect(request).to have_been_requested.twice
    expect(run.reload).to be_completed
    expect(run.tool_calls.sole).to have_attributes(name: 'list_labels', status: 'completed')
    expect(thread.copilot_messages.assistant_thinking.sole.message['status']).to eq('completed')
    expect(account.current_usage_period.copilot_responses_consumed).to eq(1)
  end

  it 'registers only the available read tools and the local proposal tool in its prompt' do
    tools = service.instance_variable_get(:@tools).map(&:name)
    prompt = service.instance_variable_get(:@messages).first.fetch(:content)

    expect(tools).to include('get_conversation', 'propose_action', 'get_data', 'display')
    expect(tools & %w[review_conversations continue_review act]).to be_empty
    tools.each { |name| expect(prompt).to include("- #{name}:") }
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
end
