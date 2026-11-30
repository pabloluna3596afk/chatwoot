require 'rails_helper'

# This integration spec covers several Copilot services, so it does not follow a unit spec filename.
# rubocop:disable RSpec/SpecFilePathFormat
RSpec.describe Captain::Copilot::TurnService, :copilot_certification, type: :integration do
  let(:account) { create(:account, custom_attributes: { plan_name: 'startups' }) }
  let(:user) { create(:user, account: account) }
  let(:assistant) { create(:captain_assistant, account: account) }
  let(:thread) { create(:captain_copilot_thread, account: account, user: user, assistant: assistant) }
  let(:inbox) { create(:inbox, account: account) }
  let(:conversation) { create(:conversation, account: account, inbox: inbox) }

  before do
    put_account_on_plan(account)
    allow(ChatwootApp).to receive(:chatwoot_cloud?).and_return(true)
    allow(account).to receive(:feature_enabled?).and_call_original
    allow(account).to receive(:feature_enabled?).with('captain_integration').and_return(true)
  end

  it 'enforces the shared tool call budget' do
    limiter = Captain::Copilot::ToolCallLimiter.new

    expect(Array.new(20) { limiter.consume! }).to eq((1..20).to_a)
    expect { limiter.consume! }.to raise_error(ArgumentError, 'Copilot allows at most 20 tool calls per turn')
  end

  describe 'reply suggestion billing' do
    let(:runner) { instance_double(Captain::Assistant::AgentRunnerService, last_run_result: nil) }
    let(:response) do
      {
        'response_parts' => [{ 'text' => 'A suggested reply', 'citation_indexes' => [] }],
        'response' => 'A suggested reply', 'reasoning' => 'Based on the conversation.'
      }
    end

    before do
      create(:inbox_member, user: user, inbox: inbox)
      create(:message, conversation: conversation, account: account, inbox: inbox,
                       message_type: :incoming, content: 'Can you help?')
      allow(Captain::Assistant::AgentRunnerService).to receive(:new).and_return(runner)
      allow(assistant).to receive(:trusted_citation_urls).with(nil).and_return({})
    end

    it 'consumes one credit and records the successful provider event' do
      usage = account.current_usage_period
      allow(runner).to receive(:generate_response) do
        Llm::UsageContext.record_operation(model: 'gpt-6-luna', provider: 'openai', status: 'ok')
        response
      end
      service = Captain::Copilot::ReplySuggestionService.new(
        assistant: assistant, conversation_id: conversation.display_id,
        user_id: user.id, copilot_thread_id: thread.id
      )

      expect(service.generate_response).to eq(response)
      expect(usage.reload.copilot_responses_consumed).to eq(1)
      expect(AiUsageReservation.joins(:account_plan_usage).where(
               account_plan_usages: { account_id: account.id }, bucket: 'copilot'
             )).to be_empty
      expect(AiUsageEvent.where(account: account, feature: 'copilot_reply_suggestion').pluck(:status)).to eq(['ok'])
    end

    it 'releases the failed reservation and records the provider error' do
      usage = account.current_usage_period
      allow(runner).to receive(:generate_response) do
        Llm::UsageContext.record_operation(model: 'gpt-6-luna', provider: 'openai', status: 'error')
        { 'error' => true, 'reasoning' => 'Provider unavailable.' }
      end
      service = Captain::Copilot::ReplySuggestionService.new(
        assistant: assistant, conversation_id: conversation.display_id,
        user_id: user.id, copilot_thread_id: thread.id
      )

      expect { service.generate_response }.to raise_error(Captain::Copilot::ReplySuggestionService::GenerationError)
      expect(usage.reload.copilot_responses_consumed).to eq(0)
      expect(AiUsageReservation.joins(:account_plan_usage).where(
               account_plan_usages: { account_id: account.id }, bucket: 'copilot', released_at: nil
             )).to be_empty
      expect(AiUsageEvent.where(account: account, feature: 'copilot_reply_suggestion').pluck(:status)).to eq(['error'])
    end
  end

  describe 'concurrent Copilot reservations' do
    self.use_transactional_tests = false

    include_context 'with an empty database after the example'

    let!(:limited_account) do
      create(:account).tap { |record| put_account_on_plan(record, captain_copilot_responses: 1) }
    end

    it 'admits only one reservation for the last Copilot credit' do
      ready = Queue.new
      start = Queue.new
      attempts = (1..2).map do
        Thread.new do
          ActiveRecord::Base.connection_pool.with_connection do
            ready << true
            start.pop
            limited_account.reload.reserve_captain_ai_usage!(
              bucket: :copilot, reservation_id: SecureRandom.uuid
            )
          end
        end
      end
      2.times { ready.pop }
      2.times { start << true }

      expect(attempts.map(&:value).count(true)).to eq(1)
      expect(limited_account.reload.current_usage_period.copilot_responses_consumed).to eq(1)
    ensure
      attempts&.each { |attempt| attempt.kill if attempt.alive? }
      ActiveRecord::Base.connection_pool.release_connection
    end
  end
end
# rubocop:enable RSpec/SpecFilePathFormat
