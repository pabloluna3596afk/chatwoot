require 'rails_helper'

RSpec.describe Captain::Copilot::Actions do
  let(:account) { create(:account) }
  let(:user) { create(:user, :administrator, account: account) }
  let(:inbox) { create(:inbox, account: account, enable_auto_assignment: false) }
  let(:conversation) { create(:conversation, account: account, inbox: inbox, assignee: nil) }
  let(:agent) { create(:user, account: account, role: :agent) }

  it 'freezes the agent split, uses the local assignment path and clears the AI owner' do
    create(:inbox_member, inbox: inbox, user: agent)
    other = create(:user, account: account, role: :agent)
    action = described_class.build('assign_agent', account: account, user: user, arguments: { agent_ids: [agent.id, other.id] })
    split = action.proposal_values([conversation.id, 999])
    expect(split).to eq(conversation.id.to_s => agent.id, '999' => other.id)
    bot = create(:agent_bot, account: account)
    conversation.update!(status: :pending, ai_assignee: bot)
    approved = described_class.build('assign_agent', account: account, user: user,
                                                     arguments: { agent_ids: [agent.id, other.id] }, proposal_values: split)
    expect(approved.perform(conversation)).to eq(:applied)
    expect(conversation.reload.assignee).to eq(agent)
    expect(conversation.ai_assignee).to be_nil
    expect(conversation).to be_open
  end

  it 'does not count an already unassigned bot conversation as a mutation' do
    bot = create(:agent_bot, account: account)
    create(:agent_bot_inbox, inbox: inbox, agent_bot: bot)
    conversation.update!(status: :pending, ai_assignee: bot)
    action = described_class.build('assign_agent', account: account, user: user, arguments: { agent_ids: nil })
    expect(Conversations::AssignmentService).not_to receive(:new)
    expect(action.perform(conversation)).to eq(:skipped)
    expect(conversation.reload.ai_assignee).to eq(bot)
    expect(conversation).to have_attributes(assignee_id: nil, status: 'pending')
  end

  it 'fails for an inbox outsider or a local assignment service failure' do
    action = described_class.build('assign_agent', account: account, user: user, arguments: { agent_ids: [agent.id] },
                                                   proposal_values: { conversation.id.to_s => agent.id })
    expect { action.perform(conversation) }.to raise_error(Captain::Copilot::ActionNotApplicableError, /not a member/)
    create(:inbox_member, inbox: inbox, user: agent)
    service = instance_double(Conversations::AssignmentService, perform: nil, failure_reason: 'assignee_not_found')
    allow(Conversations::AssignmentService).to receive(:new).and_return(service)
    expect { action.perform(conversation) }.to raise_error(Captain::Copilot::ActionNotApplicableError, 'assignee_not_found')
    expect(conversation.reload.assignee_id).to be_nil
  end

  it 'routes a team through the local service and its real Redis round-robin queue' do
    create(:inbox_member, inbox: inbox, user: agent)
    team = create(:team, account: account, allow_auto_assign: true)
    create(:team_member, team: team, user: agent)
    allow(OnlineStatusTracker).to receive(:get_available_users).and_return(agent.id.to_s => 'online')
    action = described_class.build('assign_team', account: account, user: user, arguments: { team_id: team.id })
    expect(action.perform(conversation)).to eq(:applied)
    expect(conversation.reload).to have_attributes(team_id: team.id, assignee_id: agent.id)
    remove = described_class.build('assign_team', account: account, user: user, arguments: { team_id: nil })
    expect(remove.perform(conversation)).to eq(:applied)
    expect(conversation.reload).to have_attributes(team_id: nil, assignee_id: agent.id)
  end

  it 'rejects foreign agents and teams and missing split snapshots' do
    foreign = create(:user)
    expect { described_class.build('assign_agent', account: account, user: user, arguments: { agent_ids: [foreign.id] }) }
      .to raise_error(ArgumentError, /No agent/)
    expect { described_class.build('assign_team', account: account, user: user, arguments: { team_id: create(:team).id }) }
      .to raise_error(ArgumentError, /No team/)
    action = described_class.build('assign_agent', account: account, user: user, arguments: { agent_ids: [agent.id] })
    expect { action.perform(conversation) }.to raise_error(KeyError)
  end

  it 'writes a private note through MessageBuilder with the approving author' do
    action = described_class.build('add_private_note', account: account, user: user, arguments: { content: 'Internal context' })
    expect(action.card([conversation.id])[:content]).to eq('Internal context')
    expect(action.perform(conversation)).to eq(:applied)
    expect(conversation.messages.outgoing.sole).to have_attributes(private: true, content: 'Internal context', sender: user)
  end

  it 'adds only inbox participants, idempotently' do
    create(:inbox_member, inbox: inbox, user: agent)
    action = described_class.build('add_participants', account: account, user: user, arguments: { user_ids: [agent.id] })
    expect(action.perform(conversation)).to eq(:applied)
    expect(action.perform(conversation)).to eq(:skipped)
    outsider = create(:user, account: account, role: :agent)
    invalid = described_class.build('add_participants', account: account, user: user, arguments: { user_ids: [outsider.id] })
    expect { invalid.perform(conversation) }.to raise_error(Captain::Copilot::ActionNotApplicableError, /Not members/)
  end

  it 'uses normal status, snooze and priority writes and preserves validation' do
    action = described_class.build('set_status', account: account, user: user,
                                                 arguments: { status: 'snoozed', snoozed_until: 1.day.from_now.iso8601 })
    expect(action.perform(conversation)).to eq(:applied)
    expect(conversation.reload).to be_snoozed
    expect(conversation.snoozed_until).to be_future
    described_class.build('set_status', account: account, user: user, arguments: { status: 'open' }).perform(conversation)
    expect(conversation.reload.snoozed_until).to be_nil
    described_class.build('set_priority', account: account, user: user, arguments: { priority: 'urgent' }).perform(conversation)
    expect(conversation.reload).to be_urgent
    expect { described_class.build('set_status', account: account, user: user, arguments: { status: 'open', snoozed_until: 1.day.from_now.iso8601 }) }
      .to raise_error(ArgumentError, /only with status snoozed/)
    expect { described_class.build('set_status', account: account, user: user, arguments: { status: 'snoozed', snoozed_until: 1.day.ago.iso8601 }) }
      .to raise_error(ArgumentError, /future/)
  end

  it 'mutes every conversation of the same contact and unblocks through the existing helper' do
    other = create(:conversation, account: account, inbox: inbox, contact: conversation.contact)
    action = described_class.build('mute', account: account, user: user, arguments: {})
    [conversation, other].each { |record| expect(action.perform(record.reload)).to eq(:applied) }
    expect(conversation.contact.reload).to be_blocked
    expect(other.reload).to be_resolved
    expect(action.perform(other)).to eq(:skipped)
    expect(described_class.build('unmute', account: account, user: user, arguments: {}).perform(other)).to eq(:applied)
    expect(other.contact.reload).not_to be_blocked
  end
end
