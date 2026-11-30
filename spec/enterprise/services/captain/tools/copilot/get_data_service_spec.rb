require 'rails_helper'

RSpec.describe Captain::Tools::Copilot::GetDataService do
  let(:account) { create(:account) }
  let(:user) { create(:user, :administrator, account: account) }
  let(:assistant) { create(:captain_assistant, account: account) }
  let(:thread) { create(:captain_copilot_thread, account: account, user: user, assistant: assistant) }
  let(:run) { CopilotRun::Turn.create!(account: account, user: user, copilot_thread: thread) }
  let(:token) { run.claim }
  let(:tool_call) { run.tool_calls.create!(call_id: 'data', name: 'get_data') }
  let(:service) { described_class.new(assistant, user: user, run: run, lease_token: token) }

  before { service.tool_call = tool_call }

  it 'lists only the resources the user may read' do
    expect(service.description).to include('- campaigns (administrators)', '- conversations')
    account.account_users.find_by!(user: user).update!(role: :agent)
    agent_service = described_class.new(assistant, user: user, run: run, lease_token: token)
    expect(agent_service.description).to include('- conversations', '- messages')
    expect(agent_service.description).not_to include('campaigns')
  end

  it 'rejects malformed types, unknown arguments and invalid filters without saving a collection' do
    [
      { resource: 'conversations', filters: {}, status: 'open' },
      { resource: 'conversations', filters: [], chart: false },
      { resource: 'conversations', filters: {}, from: '12' },
      { resource: 'conversations', filters: { newest: 5001 } },
      { resource: 'conversations', filters: { oldest_first: 'true' } },
      { resource: 'conversations', filters: { unknown: true } }
    ].each do |arguments|
      expect(service.call(**arguments)).to include(error: a_string_matching(/Invalid/))
    end
    expect(thread.copilot_runs.where(type: 'CopilotRun::Collection')).to be_empty
  end

  it 'saves a collection for its tool call without making a provider request' do
    conversation = create(:conversation, account: account)
    result = service.call(resource: 'conversations', filters: { display_id: conversation.display_id })

    expect(result).to include(total: 1, selected: 1)
    expect(thread.saved_set(result[:collection_id]).selected_ids).to eq([conversation.id])
    expect(AiUsageEvent.where(account: account)).to be_empty
  end
end
