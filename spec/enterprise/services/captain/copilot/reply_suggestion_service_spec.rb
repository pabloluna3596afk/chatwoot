require 'rails_helper'

RSpec.describe Captain::Copilot::ReplySuggestionService do
  subject(:service) do
    described_class.new(
      assistant: assistant,
      conversation_id: conversation.display_id,
      user_id: user.id,
      copilot_thread_id: copilot_thread.id
    )
  end

  let(:account) { create(:account) }

  let(:user) { create(:user, account: account) }
  let(:assistant) { create(:captain_assistant, account: account) }
  let(:inbox) { create(:inbox, account: account) }
  let(:conversation) { create(:conversation, account: account, inbox: inbox) }
  let(:copilot_thread) { create(:captain_copilot_thread, account: account, user: user, assistant: assistant) }
  let(:runner) do
    instance_double(
      Captain::Assistant::AgentRunnerService,
      last_run_result: run_result
    )
  end
  let(:run_result) { instance_double(Agents::RunResult) }
  let(:run_options) do
    Captain::Assistant::AgentRunnerService::RunOptions.new(
      source: Captain::Assistant::AgentRunnerService::REPLY_SUGGESTION_SOURCE
    )
  end
  let(:response) do
    {
      'response_parts' => [{ 'text' => "Chatwoot's mascot is Bob the Builder.", 'citation_indexes' => [1] }],
      'response' => "Chatwoot's mascot is Bob the Builder.",
      'reasoning' => 'Found the answer in the approved FAQ.'
    }
  end
  let!(:incoming_message) do
    create(:message, conversation: conversation, account: account, inbox: inbox, message_type: :incoming,
                     content: 'Who is your mascot?')
  end

  let!(:inbox_member) { create(:inbox_member, user: user, inbox: inbox) }

  before do
    account.enable_features!('captain_integration')
    put_account_on_plan(account)
    incoming_message
    allow(ChatwootApp).to receive(:chatwoot_cloud?).and_return(true)
    allow(Captain::Assistant::AgentRunnerService).to receive(:new).with(
      hash_including(
        assistant: assistant,
        conversation: conversation,
        run_options: run_options
      )
    ).and_return(runner)
    allow(runner).to receive(:generate_response).and_return(response)
    allow(assistant).to receive(:trusted_citation_urls).with(run_result).and_return(1 => 'https://example.com/mascot')
  end

  it 'discards a suggestion stopped during generation and releases its receipt without publishing' do
    request = create(:captain_copilot_message, copilot_thread: copilot_thread,
                                               message: { content: 'Suggest a reply', request_type: 'reply_suggestion' })
    allow(runner).to receive(:generate_response) do
      copilot_thread.stop
      next_message = create(:captain_copilot_message, copilot_thread: copilot_thread, message: { content: 'A new question' })
      CopilotRun::Turn.create!(account: account, user: user, copilot_thread: copilot_thread, copilot_message: next_message)
      response
    end

    result = service.generate_response

    expect(result).to include('stopped' => true, 'discarded' => true)
    expect(request.reload.message['status']).to eq('stopped')
    expect(copilot_thread.copilot_messages.assistant).to be_empty
    expect(account.current_usage_period.copilot_responses_consumed).to eq(0)
    expect(AiUsageReservation.where(released_at: nil)).to be_empty
  end

  it 'generates the suggestion with the Assistant Agent Runner in reply suggestion mode' do
    service.generate_response

    expect(Captain::Assistant::AgentRunnerService).to have_received(:new).with(
      assistant: assistant,
      conversation: conversation,
      run_options: run_options
    )
    expect(runner).to have_received(:generate_response).with(
      message_history: [{ role: 'user', content: 'Who is your mascot?' }]
    )
  end

  it 'passes the complete ordered conversation to the Assistant Agent Runner' do
    create(:message, conversation: conversation, account: account, inbox: inbox, message_type: :outgoing,
                     content: 'Please try restarting the app.')
    create(:message, conversation: conversation, account: account, inbox: inbox, message_type: :incoming,
                     content: 'It still does not work.')

    service.generate_response

    expect(runner).to have_received(:generate_response).with(
      message_history: [
        { role: 'user', content: 'Who is your mascot?' },
        { role: 'assistant', content: 'Please try restarting the app.' },
        { role: 'user', content: 'It still does not work.' }
      ]
    )
  end

  context 'with a long conversation' do
    let(:long_reply_suggestion_history) do
      [{ role: 'user', content: [{ type: 'text', text: 'Who is your mascot?' },
                                 { type: 'image_url', image_url: { url: 'https://example.com/photo.jpg' } }] }] +
        ([{ role: 'assistant', content: 'Human reply' }] * 45) + [{ role: 'user', content: 'Latest question' }]
    end

    it 'keeps long human history and images unchanged for reply suggestions' do
      attributes = { account_id: account.id, inbox_id: inbox.id, conversation_id: conversation.id,
                     message_type: :outgoing, sender_type: 'User', sender_id: user.id, private: false,
                     content: 'Human reply', created_at: Time.current, updated_at: Time.current }
      Message.create!([attributes] * 45)
      incoming_message.attachments.create!(account_id: account.id, file_type: :image, external_url: 'https://example.com/photo.jpg')
      create(:message, conversation: conversation, account: account, inbox: inbox, content: 'Latest question')

      service.generate_response

      expect(runner).to have_received(:generate_response).with(message_history: long_reply_suggestion_history)
    end
  end

  it 'discards the action without charging when an outgoing reply already exists' do
    create(:message, conversation: conversation, account: account, inbox: inbox, message_type: :outgoing,
                     content: 'Chatwoot uses Bob the Builder as its mascot.')

    expect do
      expect(service.generate_response['discarded']).to be true
    end.not_to(change { copilot_responses_used(account) })

    expect(Captain::Assistant::AgentRunnerService).not_to have_received(:new)
    expect(runner).not_to have_received(:generate_response)
    expect(copilot_thread.copilot_messages.last.message['content']).to eq(
      'The conversation changed while Copilot was drafting, so the suggestion was discarded.'
    )
  end

  it 'ignores a trailing resolution activity when the latest public message is incoming' do
    create(
      :message,
      conversation: conversation,
      account: account,
      inbox: inbox,
      message_type: :activity,
      content: 'Conversation was resolved',
      content_attributes: { activity: { type: 'conversation_status_changed', status: 'resolved' } }
    )

    service.generate_response

    expect(runner).to have_received(:generate_response).with(
      message_history: [{ role: 'user', content: 'Who is your mascot?' }]
    )
  end

  it 'persists a reply suggestion with trusted citations' do
    expect do
      service.generate_response
    end.to change(copilot_thread.copilot_messages, :count).by(1)

    message = copilot_thread.copilot_messages.last
    expect(message).to be_assistant
    expect(message.message).to eq(
      'content' => "Chatwoot's mascot is Bob the Builder. [[1](https://example.com/mascot)]",
      'reasoning' => 'Found the answer in the approved FAQ.',
      'reply_suggestion' => true
    )
  end

  it 'releases the Copilot reservation when the generated response is empty' do
    allow(runner).to receive(:generate_response).and_return('response' => '')

    expect { service.generate_response }.not_to(change { copilot_responses_used(account) })
  end

  it 'preserves raw links without adding citations when citations are disabled' do
    assistant.update!(config: assistant.config.merge('feature_citation' => false))
    allow(assistant).to receive(:trusted_citation_urls).and_call_original
    allow(runner).to receive(:generate_response).and_return(
      'response_parts' => [{ 'text' => 'Guide: https://yc.ms/eglb1H', 'citation_indexes' => [1] }],
      'response' => 'Guide: https://yc.ms/eglb1H',
      'reasoning' => 'Used the configured response guideline.'
    )

    service.generate_response

    expect(copilot_thread.copilot_messages.last.message).to include(
      'content' => 'Guide: https://yc.ms/eglb1H',
      'reply_suggestion' => true
    )
  end

  it 'charges the shared Captain response pool before the provider call' do
    expect do
      service.generate_response
    end.to change { captain_responses_used(account) }.by(1)
  end

  it 'blocks before the provider when the shared Captain pool is exhausted' do
    account.current_usage_period.update!(responses_consumed: 100)

    expect(runner).not_to receive(:generate_response)
    expect(service.generate_response).to include(error_code: 429)
  end

  it 'reports the reset date when the separate Copilot pool is exhausted' do
    account.plan.update!(captain_copilot_responses: 1)
    usage = account.current_usage_period
    usage.update!(copilot_responses_consumed: 1)
    expected_error = I18n.t('captain.copilot_limit', reset_date: usage.period_end.to_date)

    expect(runner).not_to receive(:generate_response)
    expect(service.generate_response).to include(error: expected_error, error_code: 429)
  end

  it 'charges at most once if the same action is retried after completion' do
    expect do
      service.generate_response
      service.generate_response
    end.to change { copilot_responses_used(account) }.by(1)

    expect(copilot_thread.copilot_messages.assistant.count).to eq(1)
    expect(runner).to have_received(:generate_response).once
  end

  it 'releases the reservation when an agent reply makes the generated suggestion stale' do
    allow(runner).to receive(:generate_response) do
      create(:message, conversation: conversation, account: account, inbox: inbox, message_type: :outgoing,
                       content: 'An agent handled this message.')
      response
    end

    expect do
      expect(service.generate_response['discarded']).to be true
    end.not_to(change { copilot_responses_used(account) })

    message = copilot_thread.copilot_messages.last
    expect(message).to be_assistant
    expect(message.message).to eq(
      'content' => 'The conversation changed while Copilot was drafting, so the suggestion was discarded.'
    )
  end

  it 'releases a failed attempt and charges one retry that succeeds' do
    allow(runner).to receive(:generate_response).and_return(
      { 'error' => true, 'reasoning' => 'Temporary model failure.' },
      response
    )

    expect do
      expect { service.generate_response }.to raise_error do |error|
        expect(error.class.name).to eq('Captain::Copilot::ReplySuggestionService::GenerationError')
        expect(error.message).to eq('Temporary model failure.')
      end
    end.not_to(change { copilot_responses_used(account) })

    expect do
      service.generate_response
    end.to change { copilot_responses_used(account) }.by(1)

    expect(copilot_thread.copilot_messages.assistant.count).to eq(1)
  end

  it 'persists a terminal failure response without charging' do
    expect do
      expect(service.persist_failure_response['discarded']).to be false
    end.not_to(change { copilot_responses_used(account) })

    message = copilot_thread.copilot_messages.last
    expect(message).to be_assistant
    expect(message.message).to eq(
      'content' => "Copilot couldn't generate a reply. Please try again."
    )
  end

  it 'does not replace a completed suggestion with a failure response' do
    service.generate_response

    expect do
      service.persist_failure_response
    end.not_to change(copilot_thread.copilot_messages, :count)

    expect(copilot_thread.copilot_messages.last.message['reply_suggestion']).to be true
  end

  it 'does not use a conversation the user cannot access' do
    custom_role = create(:custom_role, account: account, permissions: [])
    account.account_users.find_by!(user: user).update!(role: :agent, custom_role: custom_role)

    expect do
      expect(service.generate_response['discarded']).to be false
    end.not_to(change { copilot_responses_used(account) })

    expect(runner).not_to have_received(:generate_response)
    expect(copilot_thread.copilot_messages.last.message).to eq(
      'content' => "Copilot couldn't generate a reply. Please try again."
    )
  end

  it 'releases the reservation when access is lost during the provider run' do
    allow(runner).to receive(:generate_response) do
      inbox_member.destroy!
      response
    end

    expect do
      expect(service.generate_response['discarded']).to be false
    end.not_to(change { copilot_responses_used(account) })

    expect(copilot_thread.copilot_messages.last.message).to eq(
      'content' => "Copilot couldn't generate a reply. Please try again."
    )
  end

  it 'does not persist an Agent Runner error as a customer reply' do
    allow(runner).to receive(:generate_response).and_return(
      'error' => true,
      'reasoning' => 'The model request failed.'
    )

    expect { service.generate_response }.to raise_error do |error|
      expect(error.class.name).to eq('Captain::Copilot::ReplySuggestionService::GenerationError')
      expect(error.message).to eq('The model request failed.')
    end
    expect(copilot_thread.copilot_messages).to be_empty
  end

  describe 'Langfuse metadata' do
    let(:span) { instance_double(OpenTelemetry::Trace::Span, set_attribute: nil) }
    let(:tracer) { instance_double(OpenTelemetry::Trace::Tracer) }

    before do
      allow(ChatwootApp).to receive(:otel_enabled?).and_return(true)
      allow(OpentelemetryConfig).to receive(:tracer).and_return(tracer)
      allow(tracer).to receive(:in_span).and_yield(span)
    end

    around do |example|
      with_modified_env('LANGFUSE_CAPTURE_CONTENT' => nil) { example.run }
    end

    it 'records a successful suggestion as not discarded and charged' do
      service.generate_response

      expect(span).to have_received(:set_attribute).with('langfuse.trace.metadata.discarded', 'false')
      expect(span).to have_received(:set_attribute).with('langfuse.trace.metadata.credit_used', 'true')
    end

    it 'redacts generated customer text from traces by default' do
      secret_response = response.merge('response' => 'SECRETO-XYZ-123',
                                       'response_parts' => [{ 'text' => 'SECRETO-XYZ-123', 'citation_indexes' => [] }])
      allow(runner).to receive(:generate_response).and_return(secret_response)

      service.generate_response

      expect(span).to have_received(:set_attribute).with(
        'langfuse.trace.output', Integrations::LlmInstrumentationHelpers.instrumentation_content(secret_response.to_json)
      )
      expect(span).not_to have_received(:set_attribute).with('langfuse.trace.output', include('SECRETO-XYZ-123'))
    end

    it 'captures generated customer text only when explicitly enabled' do
      secret_response = response.merge('response' => 'SECRETO-XYZ-123',
                                       'response_parts' => [{ 'text' => 'SECRETO-XYZ-123', 'citation_indexes' => [] }])
      allow(runner).to receive(:generate_response).and_return(secret_response)

      with_modified_env('LANGFUSE_CAPTURE_CONTENT' => 'true') { service.generate_response }

      expect(span).to have_received(:set_attribute).with('langfuse.trace.output', secret_response.to_json)
    end

    it 'records a stale suggestion as discarded and not charged' do
      allow(runner).to receive(:generate_response) do
        create(:message, conversation: conversation, account: account, inbox: inbox, message_type: :outgoing)
        response
      end

      service.generate_response

      expect(span).to have_received(:set_attribute).with('langfuse.trace.metadata.discarded', 'true')
      expect(span).to have_received(:set_attribute).with('langfuse.trace.metadata.credit_used', 'false')
    end

    it 'records a retryable failure as not discarded and not charged' do
      allow(runner).to receive(:generate_response).and_return('error' => true, 'reasoning' => 'Temporary failure')

      expect { service.generate_response }.to raise_error(described_class::GenerationError)

      expect(span).to have_received(:set_attribute).with('langfuse.trace.metadata.discarded', 'false')
      expect(span).to have_received(:set_attribute).with('langfuse.trace.metadata.credit_used', 'false')
    end
  end
end
