require 'rails_helper'

RSpec.describe 'Copilot suggestions with approved MCP tools', type: :request do
  let(:account) { create(:account) }
  let(:other_account) { create(:account) }
  let(:assistant) { create(:captain_assistant, account: account) }
  let(:user) { create(:user, account: account) }
  let(:inbox) { create(:inbox, account: account) }
  let(:conversation) { create(:conversation, account: account, inbox: inbox) }
  let(:thread) { create(:captain_copilot_thread, account: account, user: user, assistant: assistant) }
  let(:server) do
    Captain::McpServer.create!(account: account, assistant: assistant, name: 'Example', url: 'https://mcp.example.com/mcp')
  end
  let(:fake) { FakeMcpServer.new }
  let(:engine) { instance_double(Agents::AgentRunner) }
  let(:agents) { [] }
  let(:receipts) { [] }
  let(:service) do
    Captain::Copilot::ReplySuggestionService.new(assistant: assistant, conversation_id: conversation.display_id,
                                                 user_id: user.id, copilot_thread_id: thread.id)
  end

  before do
    account.enable_features!('captain_integration')
    put_account_on_plan(account, captain_copilot_responses: 1)
    put_account_on_plan(other_account, captain_copilot_responses: 1)
    create(:inbox_member, user: user, inbox: inbox)
    create(:message, account: account, inbox: inbox, conversation: conversation, message_type: :incoming, content: 'Find my order')
    create(:captain_copilot_message, copilot_thread: thread, message: { content: 'Suggest a reply', request_type: 'reply_suggestion' })
    allow(ChatwootApp).to receive_messages(chatwoot_cloud?: true, otel_enabled?: false)
    fake.tools = [true, false].map do |read_only|
      { name: read_only ? 'lookup' : 'refund', description: 'Example', inputSchema: { type: 'object', properties: {} },
        annotations: { readOnlyHint: read_only } }
    end
    allow(SsrfFilter::DEFAULT_RESOLVER).to receive(:call).and_return([IPAddr.new('93.184.216.34')])
    stub_request(:any, server.url).to_rack(fake)
    definitions = Captain::Mcp::Connection.new(server).tool_definitions.index_by { |definition| definition['name'] }
    server.sync_tools(definitions.transform_values { {} }, definitions)
    allow(Agents::Runner).to receive(:with_agents) do |*built|
      agents.concat(built)
      engine
    end
    allow(engine).to receive(:on_tool_complete).and_return(engine)
  end

  %w[useful stale stopped failed].each do |outcome|
    it "keeps one Copilot reservation and settles #{outcome} output without charging another account" do # rubocop:disable RSpec/MultipleExpectations
      allow(engine).to receive(:run) do |_input, context:, **_options|
        mcp = agents.sole.tools.grep(Captain::Tools::McpTool)
        expect(mcp.map(&:name)).to eq([server.tools.find_by!(name: 'lookup').captain_name])
        2.times do
          usage = Llm::UsageContext.current
          receipts << usage[:reservation_id]
          expect(usage[:bucket]).to eq('copilot')
          expect(AiUsageReservation.find_by!(reservation_id: usage[:reservation_id]).units).to eq(1)
          expect(mcp.sole.perform(Struct.new(:state).new(context[:state]))).to eq('Called lookup')
        end
        case outcome
        when 'stale'
          create(:message, account: account, inbox: inbox, conversation: conversation, message_type: :incoming, content: 'A newer request')
        when 'stopped' then thread.stop
        when 'failed' then raise Faraday::TimeoutError, 'provider stalled'
        end
        instance_double(Agents::RunResult, error: nil, context: context,
                                           output: { 'response_parts' => [{ 'text' => 'Your order is ready.', 'citation_indexes' => [] }] })
      end
      if outcome == 'failed'
        expect { service.generate_response }.to raise_error(Captain::Copilot::ReplySuggestionService::GenerationError)
      else
        service.generate_response
      end
      expect(receipts.uniq.size).to eq(1)
      expect(account.current_usage_period.reload.copilot_responses_consumed).to eq(outcome == 'useful' ? 1 : 0)
      expect(account.current_usage_period.responses_consumed).to eq(0)
      expect(other_account.current_usage_period.copilot_responses_consumed).to eq(0)
      expect(AiUsageReservation.where(released_at: nil)).to be_empty
    end
  end
end
