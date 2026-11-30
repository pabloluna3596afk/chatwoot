require 'rails_helper'

RSpec.describe Captain::Copilot::TurnTranscript do
  let(:thread) { create(:captain_copilot_thread) }
  let(:message) { create(:captain_copilot_message, copilot_thread: thread, message: { content: 'Current question' }) }
  let(:run) { CopilotRun::Turn.create!(account: thread.account, user: thread.user, copilot_thread: thread, copilot_message: message) }
  let(:context) { RubyLLM.context { |config| config.openai_api_key = 'test-key' } }
  let(:chat) { RubyLLM.chat(model: 'gpt-6-luna', protocol: :responses, context: context) }
  let(:transcript) { described_class.new(run, chat, protocol: :responses) }

  it 'replays historical user and assistant messages without creating runs or rewriting their payloads' do
    old = create(:captain_copilot_message, copilot_thread: thread, message: { content: 'Old question' })
    create(:captain_copilot_message, copilot_thread: thread, message_type: :assistant, message: { content: 'Old answer', error: false })
    run
    transcript.load

    expect(chat.messages.map(&:content)).to eq(['Old question', 'Old answer', 'Current question'])
    expect(old.reload.copilot_run).to be_nil
    expect(CopilotRun.count).to eq(1)
  end

  it 'restores the durable current transcript without sending the user message twice' do
    transcript.load
    chat.add_message(role: :assistant, content: 'Draft')
    transcript.save(run.claim)
    restarted = RubyLLM.chat(model: 'gpt-6-luna', protocol: :responses, context: context)
    described_class.new(run.reload, restarted, protocol: :responses).load

    expect(restarted.messages.map(&:content)).to eq(['Current question', 'Draft'])
  end

  it 'does not replay oversized tool results from earlier turns beyond the history budget' do
    old = create(:captain_copilot_message, copilot_thread: thread, message: { content: 'Old question' })
    prior = CopilotRun::Turn.create!(account: thread.account, user: thread.user, copilot_thread: thread, copilot_message: old, status: :completed)
    prior.update!(transcript: { identity: transcript.instance_variable_get(:@identity),
                                messages: [{ role: 'assistant', content: 'x' * Captain::Copilot::Limits::HISTORY_CHARACTERS }] })
    transcript.load

    expect(chat.messages.sum { |item| item.content.to_s.length }).to be <= Captain::Copilot::Limits::HISTORY_CHARACTERS
  end
end
