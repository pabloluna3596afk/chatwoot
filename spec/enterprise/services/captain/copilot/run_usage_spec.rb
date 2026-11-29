require 'rails_helper'

RSpec.describe Captain::Copilot::RunUsage do
  let(:account) { create(:account) }
  let(:thread) { create(:captain_copilot_thread, account: account) }
  let(:turn) { CopilotRun::Turn.create!(account: account, user: thread.user, copilot_thread: thread) }
  let(:usage) { described_class.new(turn) }
  let(:token) { turn.claim }

  before do
    put_account_on_plan(account, captain_copilot_responses: 1)
    account.enable_features!('captain_integration')
  end

  it 'persists one receipt and allows its owner to continue with no available balance after a restart' do
    usage.reserve!(lease_token: token)
    receipt = turn.reload.context.fetch('reservation_id')
    restarted = described_class.new(CopilotRun.find(turn.id))

    expect(restarted.reserve!(lease_token: token)).to be(true)
    expect(account.reload.copilot_responses_available?).to be(false)
    expect(turn.ensure_can_continue!).to be(true)
    expect(AiUsageReservation.where(reservation_id: receipt).count).to eq(1)
    expect(account.current_usage_period.copilot_responses_consumed).to eq(1)
  end

  it 'denies an unreserved turn and a disabled account before provider work' do
    expect { usage.ensure_can_continue! }.to(raise_error { |error| expect(error.class.name).to eq('Captain::Copilot::LimitExceededError') })
    account.disable_features!('captain_integration')

    expect { usage.reserve!(lease_token: token) }.to(raise_error { |error| expect(error.class.name).to eq('Captain::Copilot::LimitExceededError') })
    expect(AiUsageReservation.count).to eq(0)
    expect(turn.reload.context).not_to have_key('usage_state')
  end

  it 'revalidates the gate without requiring a second available unit' do
    usage.reserve!(lease_token: token)
    account.disable_features!('captain_integration')

    expect { turn.ensure_can_continue! }.to(raise_error { |error| expect(error.class.name).to eq('Captain::Copilot::LimitExceededError') })
    expect { turn.ensure_can_continue!(credits: false) }.to(raise_error do |error|
      expect(error.class.name).to eq('Captain::Copilot::LimitExceededError')
      expect(error.message).to eq('Captain integration is not enabled for this account')
    end)
    expect(usage.release!(lease_token: token)).to be(true)
  end

  it 'rejects a mutation before its effect when the Captain gate is revoked' do
    usage.reserve!(lease_token: token)
    account.disable_features!('captain_integration')
    original_title = thread.title

    expect do
      usage.mark_mutation_applied!(lease_token: token) { thread.update!(title: 'Changed') }
    end.to(raise_error { |error| expect(error.class.name).to eq('Captain::Copilot::LimitExceededError') })

    expect(thread.reload.title).to eq(original_title)
    expect(turn.reload.context['mutation_applied']).to be_nil
  end

  it 'finalizes exactly once and cannot reserve the finalized turn again' do
    usage.reserve!(lease_token: token)
    reference = turn.context.fetch('reservation_id')

    expect(usage.finalize!(lease_token: token)).to be(true)
    restarted = described_class.new(CopilotRun.find(turn.id))
    expect(restarted.finalize!(lease_token: token)).to be(false)
    expect(restarted.release!(lease_token: token)).to be(false)
    expect { restarted.reserve!(lease_token: token) }.to raise_error(ArgumentError, /already closed/)
    expect(turn.reload.context['usage_state']).to eq('finalized')
    expect(AiUsageReservation.exists?(reservation_id: reference)).to be(false)
    expect(account.current_usage_period.copilot_responses_consumed).to eq(1)
  end

  it 'refunds an unsuccessful turn once and keeps its durable released state' do
    usage.reserve!(lease_token: token)

    expect(usage.release!(lease_token: token)).to be(true)
    restarted = described_class.new(CopilotRun.find(turn.id))
    expect(restarted.release!(lease_token: token)).to be(false)
    expect(restarted.finalize!(lease_token: token)).to be(false)
    expect(turn.reload.context['usage_state']).to eq('released')
    expect(account.current_usage_period.copilot_responses_consumed).to eq(0)
  end

  it 'does not publish a second useful response when finalize is retried' do
    usage.reserve!(lease_token: token)
    2.times do
      usage.finalize!(lease_token: token) do
        thread.copilot_messages.create!(message_type: :assistant, message: { content: 'Useful answer' })
      end
    end

    expect(thread.copilot_messages.reload.count).to eq(1)
    expect(account.current_usage_period.copilot_responses_consumed).to eq(1)
  end

  it 'consumes a turn with a durable applied mutation even if its summary fails' do
    usage.reserve!(lease_token: token)
    usage.mark_mutation_applied!(lease_token: token)

    described_class.new(CopilotRun.find(turn.id)).release!(lease_token: token)

    expect(turn.reload.context).to include('usage_state' => 'finalized', 'mutation_applied' => true)
    expect(account.current_usage_period.copilot_responses_consumed).to eq(1)
  end

  it 'records a child mutation under parent then child locks while the parent is parked' do
    usage.reserve!(lease_token: token)
    tool = turn.tool_calls.create!(call_id: 'child-1', name: 'review_conversations')
    child = CopilotRun::Review.create!(account: account, user: thread.user, copilot_thread: thread,
                                       copilot_tool_call: tool, source_run: turn,
                                       context: { criteria: 'Find issues', turn_start: 0, turn_limit: 1 })
    child_token = child.claim
    turn.release!(:awaiting_background_run)

    described_class.new(child).mark_mutation_applied!(lease_token: child_token) { thread.update!(title: 'Changed') }
    expect(turn.reload.context['mutation_applied']).to be(true)
    turn.update!(status: :queued)
    resumed_token = turn.claim
    usage.release!(lease_token: resumed_token)

    expect(turn.reload.context['usage_state']).to eq('finalized')
    expect(thread.reload.title).to eq('Changed')
    expect(account.current_usage_period.copilot_responses_consumed).to eq(1)
  end

  it 'rolls back a mutation and its marker together when execution fails' do
    usage.reserve!(lease_token: token)
    original_title = thread.title

    expect do
      usage.mark_mutation_applied!(lease_token: token) do
        thread.update!(title: 'Changed')
        raise 'mutation crashed'
      end
    end.to raise_error(RuntimeError, 'mutation crashed')

    expect(thread.reload.title).to eq(original_title)
    expect(turn.reload.context['mutation_applied']).to be_nil
    usage.release!(lease_token: token)
    expect(account.current_usage_period.copilot_responses_consumed).to eq(0)
  end

  it 'commits a useful response together with its settlement and rolls back both on a crash' do
    usage.reserve!(lease_token: token)
    expect do
      usage.finalize!(lease_token: token) do
        thread.copilot_messages.create!(message_type: :assistant, message: { content: 'Useful answer' })
        raise 'worker crashed'
      end
    end.to raise_error(RuntimeError, 'worker crashed')

    expect(turn.reload.context['usage_state']).to eq('reserved')
    expect(AiUsageReservation.exists?(reservation_id: turn.context['reservation_id'])).to be(true)
    expect(thread.copilot_messages.reload).to be_empty
    expect(usage.finalize!(lease_token: token)).to be(true)
  end

  it 'rolls back a refund and its durable state when the final state write crashes' do
    usage.reserve!(lease_token: token)
    allow(turn).to receive(:update!).and_raise('state write failed')

    expect { usage.release!(lease_token: token) }.to raise_error(RuntimeError, 'state write failed')
    expect(turn.reload.context['usage_state']).to eq('reserved')
    expect(account.current_usage_period.copilot_responses_consumed).to eq(1)
    expect(AiUsageReservation.find_by!(reservation_id: turn.context['reservation_id']).released_at).to be_nil
  end

  it 'rolls back the initial debit if persisting the reservation on the turn crashes' do
    lease = token
    allow(turn).to receive(:update!).and_raise('reservation state write failed')

    expect { usage.reserve!(lease_token: lease) }.to raise_error(RuntimeError, 'reservation state write failed')
    expect(AiUsageReservation.count).to eq(0)
    expect(account.current_usage_period.copilot_responses_consumed).to eq(0)
    expect(turn.reload.context).not_to have_key('reservation_id')
  end

  it 'refunds the original extra allocation only once' do
    account.plan.update!(captain_copilot_responses: 0)
    balance = account.grant_extra_balance!(bucket: :copilot, units: 1, source: :courtesy, expires_at: 1.day.from_now)
    usage.reserve!(lease_token: token)
    expect(balance.reload.units_remaining).to eq(0)

    usage.release!(lease_token: token)
    usage.release!(lease_token: token)

    expect(balance.reload.units_remaining).to eq(1)
    expect(account.current_usage_period.copilot_responses_consumed).to eq(0)
  end

  it 'does not restore expired extra units' do
    account.plan.update!(captain_copilot_responses: 0)
    balance = account.grant_extra_balance!(bucket: :copilot, units: 1, source: :courtesy, expires_at: 1.day.from_now)
    usage.reserve!(lease_token: token)
    balance.update!(expires_at: 1.second.ago)

    usage.release!(lease_token: token)

    expect(balance.reload.units_remaining).to eq(0)
    expect(account.extra_available(:copilot)).to eq(0)
  end

  it 'finalizes an extra-funded turn once after a period change' do
    account.plan.update!(captain_copilot_responses: 0)
    balance = account.grant_extra_balance!(bucket: :copilot, units: 1, source: :courtesy, expires_at: 1.day.from_now)
    usage.reserve!(lease_token: token)
    account.reset_response_usage

    expect(usage.finalize!(lease_token: token)).to be(true)
    expect(usage.finalize!(lease_token: token)).to be(false)
    expect(usage.release!(lease_token: token)).to be(false)
    expect(balance.reload.units_remaining).to eq(0)
    expect(turn.reload.context['usage_state']).to eq('finalized')
  end

  it 'continues across a period change and refunds the original period' do
    usage.reserve!(lease_token: token)
    original = account.current_usage_period
    account.reset_response_usage
    account.reserve_captain_ai_usage!(bucket: :copilot)

    expect(usage.ensure_can_continue!).to be(true)
    usage.with_context { expect { Llm::MeteringGuard.check! }.not_to raise_error }
    usage.release!(lease_token: token)

    expect(original.reload.copilot_responses_consumed).to eq(0)
    expect(account.current_usage_period.copilot_responses_consumed).to eq(1)
  end

  it 'preserves the shared response pool when Copilot has no separate allowance' do
    account.plan.update!(captain_copilot_responses: nil, monthly_messages: 1)
    usage.reserve!(lease_token: token)

    expect(account.reload.copilot_responses_available?).to be(false)
    expect(usage.ensure_can_continue!).to be(true)
    usage.release!(lease_token: token)
    expect(account.usage_limits.dig(:captain, :responses, :current_available)).to eq(1)
  end

  it 'keeps no-plan accounts unmetered while persisting idempotent settlement' do
    account.update_columns(plan_id: nil, plan_started_at: nil) # rubocop:disable Rails/SkipsModelValidations
    account.enable_features!('captain_integration')
    usage.reserve!(lease_token: token)

    expect(turn.context['usage_metered']).to be(false)
    usage.with_context { expect { Llm::MeteringGuard.check! }.not_to raise_error }
    expect(usage.finalize!(lease_token: token)).to be(true)
    expect(usage.release!(lease_token: token)).to be(false)
    expect(AiUsageReservation.count).to eq(0)
  end

  it 'releases an unsuccessful no-plan turn once without fabricating a receipt' do
    account.update_columns(plan_id: nil, plan_started_at: nil) # rubocop:disable Rails/SkipsModelValidations
    account.enable_features!('captain_integration')
    usage.reserve!(lease_token: token)

    expect(usage.release!(lease_token: token)).to be(true)
    expect(usage.release!(lease_token: token)).to be(false)
    expect(turn.reload.context['usage_state']).to eq('released')
    expect(AiUsageReservation.count).to eq(0)
  end

  it 'shares its receipt and usage group with child calls while recording each provider event' do
    usage.reserve!(lease_token: token)
    tool = turn.tool_calls.create!(call_id: 'review-1', name: 'review_conversations')
    child = CopilotRun::Review.create!(account: account, user: thread.user, copilot_thread: thread,
                                       copilot_tool_call: tool, source_run: turn,
                                       context: { criteria: 'Find issues', turn_start: 0, turn_limit: 1 })
    child_usage = described_class.new(child)

    %w[copilot_review copilot_screening].each do |feature|
      child_usage.with_context(feature: feature) do
        Llm::MeteringGuard.check!
        Llm::UsageContext.record_operation(model: 'test-model', provider: 'test', status: 'ok', response: {})
      end
    end

    events = AiUsageEvent.where(account: account)
    expect(events.pluck(:bucket)).to eq(%w[copilot copilot])
    expect(events.pluck(:usage_group_id).uniq).to eq([turn.context['usage_group_id']])
    expect(account.current_usage_period.copilot_responses_consumed).to eq(1)
  end

  it 'does not settle or reserve with an expired or replaced lease' do
    usage.reserve!(lease_token: token)
    turn.update!(lease_until: 1.second.ago)

    expect { usage.finalize!(lease_token: token) }.to(raise_error { |error| expect(error.class.name).to eq('Captain::Copilot::LeaseLostError') })
    replacement = turn.claim
    expect { usage.release!(lease_token: token) }.to(raise_error { |error| expect(error.class.name).to eq('Captain::Copilot::LeaseLostError') })
    expect(usage.reserve!(lease_token: replacement)).to be(true)
    expect(usage.release!(lease_token: replacement)).to be(true)
  end
end
