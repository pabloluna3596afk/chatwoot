require 'rails_helper'

RSpec.describe Captain::Conversation::ResponseBuilderJob, type: :job do
  let(:account) { create(:account, custom_attributes: { plan_name: 'startups' }) }
  let(:inbox) { create(:inbox, account: account) }
  let(:assistant) { create(:captain_assistant, account: account) }

  before do
    account.enable_features!('captain_integration')
    put_account_on_plan(account)
  end

  describe '#perform' do
    let(:conversation) { create(:conversation, inbox: inbox, account: account, status: :pending) }
    let(:mock_llm_chat_service) { instance_double(Captain::Llm::AssistantChatService) }
    let(:mock_agent_runner_service) { instance_double(Captain::Assistant::AgentRunnerService) }
    let(:mock_action_classifier_service) { instance_double(Captain::Llm::AssistantActionClassifierService) }
    let(:mock_false_promise_service) { instance_double(Captain::Llm::AssistantFalsePromiseService) }
    let(:assistant_model) { Llm::Models.default_model_for('assistant') }
    let!(:responding_to_message) { create(:message, account: account, conversation: conversation, content: 'Hello', message_type: :incoming) }
    let(:v2_response_parts) { [{ 'text' => 'Hey, welcome to Captain V2', 'citation_indexes' => [] }] }

    before do
      allow(ChatwootApp).to receive(:chatwoot_cloud?).and_return(true)
      allow(inbox).to receive(:captain_active?).and_return(true)
      allow(Captain::Llm::AssistantChatService).to receive(:new).and_return(mock_llm_chat_service)
      allow(mock_llm_chat_service).to receive(:generate_response).and_return({ 'response' => 'Hey, welcome to Captain Specs' })
      allow(Captain::Assistant::AgentRunnerService).to receive(:new).and_return(mock_agent_runner_service)
      allow(mock_agent_runner_service).to receive(:generate_response).and_return({
                                                                                   'response_parts' => v2_response_parts,
                                                                                   'response' => 'Hey, welcome to Captain V2',
                                                                                   'reasoning' => 'A friendly greeting'
                                                                                 })
      allow(mock_agent_runner_service).to receive(:last_run_result).and_return(nil)
      allow(mock_agent_runner_service).to receive(:response_discarded?).and_return(false)
      allow(mock_agent_runner_service).to receive(:handoff_completed?).and_return(false)
      allow(Captain::Llm::AssistantActionClassifierService).to receive(:new).and_return(mock_action_classifier_service)
      allow(mock_action_classifier_service).to receive(:classify).and_return({ 'action' => 'continue' })
      allow(Captain::Llm::AssistantFalsePromiseService).to receive(:new).and_return(mock_false_promise_service)
      allow(mock_false_promise_service).to receive(:detect).and_return({ 'decision' => 'safe', 'reason' => 'safe_response' })
    end

    it 'delivers the customer-language response when browser and account languages differ' do
      account.enable_features!(:captain_integration_v2)
      account.update!(locale: 'en')
      create(:captain_inbox, inbox: inbox, captain_assistant: assistant)
      conversation.update!(ai_assignee: assistant, additional_attributes: { 'browser_language' => 'fr', 'conversation_language' => 'es' })
      responding_to_message.update!(content: 'Necesito ayuda con mi pedido')
      allow(mock_agent_runner_service).to receive(:generate_response).and_return(
        'response_parts' => [{ 'text' => 'Puedo ayudarte con tu pedido.', 'citation_indexes' => [] }]
      )

      described_class.perform_now(conversation, assistant, responding_to_message.id)

      expect(conversation.messages.outgoing.where(private: false).last.content).to eq('Puedo ayudarte con tu pedido.')
    end

    it 'still delivers a reply after a voice note is rejected by transcription' do
      account.enable_features!(:captain_integration_v2)
      create(:captain_inbox, inbox: inbox, captain_assistant: assistant)
      conversation.update!(ai_assignee: assistant)
      attachment = responding_to_message.attachments.create!(account_id: account.id, file_type: :audio,
                                                             file: fixture_file_upload('public/audio/widget/ding.mp3'))
      transcription = Messages::AudioTranscriptionService.new(attachment, assistant: true)
      allow(Messages::AudioTranscriptionService).to receive(:new).and_call_original
      allow(Messages::AudioTranscriptionService).to receive(:new).with(attachment, assistant: true).and_return(transcription)
      allow(transcription).to receive(:preflight_error).and_return(nil)
      allow(transcription).to receive(:quota_details).and_return(units: 1)
      allow(transcription).to receive(:transcribe_audio).and_raise(Faraday::BadRequestError)

      described_class.perform_now(conversation, assistant, responding_to_message.id)

      expect(transcription).to have_received(:transcribe_audio)
      expect(conversation.messages.outgoing.where(private: false).last.content).to eq('Hey, welcome to Captain V2')
      expect(conversation.reload).to be_pending
    end

    it 'stops a fourteen-turn courtesy simulator after four real V2 reply jobs' do
      account.enable_features!(:captain_integration_v2)
      create(:captain_inbox, inbox: inbox, captain_assistant: assistant)
      conversation.update!(ai_assignee: assistant)
      allow(mock_agent_runner_service).to receive(:generate_response).and_return(
        'response_parts' => [{ 'text' => 'You are welcome', 'citation_indexes' => [] }],
        'probable_complete' => true, 'expects_customer_reply' => false
      )
      reviewer = instance_double(Captain::ConversationCompletionService, perform: { complete: true, reason: 'Done' })
      allow(Captain::ConversationCompletionService).to receive(:new).and_return(reviewer)
      start = 1.second.from_now
      14.times do |index|
        travel_to(start + (index * 10.seconds)) do
          next unless conversation.reload.pending?

          message = create(:message, conversation: conversation, account: account, message_type: :incoming, content: 'Thanks')
          described_class.perform_now(conversation, assistant, message.id)
        end
      end
      expect(conversation.reload).to be_resolved
      expect(conversation.messages.outgoing.where(private: false).count).to eq(4)
      expect(mock_agent_runner_service).to have_received(:generate_response).exactly(4).times
      expect(reviewer).to have_received(:perform).once
      expect(account.current_usage_period.reload.responses_consumed).to eq(4)
    end

    [true, false].each do |v2|
      it "still delivers V#{v2 ? 2 : 1} when the decision insert fails" do
        v2 ? account.enable_features!(:captain_integration_v2) : account.disable_features!(:captain_integration_v2)
        allow(Captain::Decision).to receive(:create_or_find_by!).and_raise(ActiveRecord::StatementInvalid, 'logging unavailable')
        described_class.perform_now(conversation, assistant, responding_to_message.id)
        expect(conversation.messages.outgoing.where(private: false).count).to eq(1)
        expect(conversation.reload.status).to eq('pending')
        expect(conversation.captain_decisions).to be_empty
      end
    end

    it 'stores a bounded operational reply reason without adding it to message events' do
      account.disable_features!(:captain_integration_v2)
      allow(mock_llm_chat_service).to receive(:generate_response).and_return('response' => 'Delivered', 'reasoning' => 'x' * 600)
      described_class.perform_now(conversation, assistant, responding_to_message.id)
      decision = conversation.captain_decisions.sole
      expect(decision.reason_text).to eq('x' * 500)
      expect(decision.anchor_message.push_event_data.to_json).not_to include('x' * 500, 'captain_decisions')
    end

    it 'does not invent a deducted credit for an account without a billing period' do
      account.disable_features!(:captain_integration_v2)
      account.update_columns(plan_id: nil, plan_started_at: nil) # rubocop:disable Rails/SkipsModelValidations -- represent an unmetered account
      account.reload
      described_class.perform_now(conversation, assistant, responding_to_message.id)
      expect(conversation.messages.outgoing.where(private: false).count).to eq(1)
      expect(conversation.captain_decisions.sole.technical_details).not_to have_key('credits_consumed')
    end

    context 'when a prepared Flow or template is delivered' do
      let(:inbox) do
        create(:channel_whatsapp, account: account, provider: 'whatsapp_cloud', sync_templates: false, validate_provider_config: false).inbox
      end

      before { account.enable_features!(:captain_integration_v2) }

      %w[flow template].each do |kind|
        it "anchors the #{kind} reply decision to the message actually returned by delivery" do
          resource = kind == 'flow' ? 1 : { name: 'welcome', language: 'en' }
          request = Captain::Messaging::Request.new(kind: kind, resource: resource, responding_to_message_id: responding_to_message.id)
          allow(Captain::Messaging::Intent).to receive(:take).and_return(request)
          service = instance_double(Captain::Messaging::SendService)
          allow(Captain::Messaging::SendService).to receive(:new).and_return(service)
          allow(service).to receive(:perform) do
            sent = create(:message, account: account, inbox: inbox, conversation: conversation, sender: assistant,
                                    message_type: :outgoing, content: "Prepared #{kind}")
            Captain::Messaging::SendService::Result.new(status: :sent, message: sent)
          end
          described_class.perform_now(conversation, assistant, responding_to_message.id)
          expect(conversation.captain_decisions.sole).to have_attributes(kind: 'reply', outcome: 'created',
                                                                         anchor_message_id: conversation.messages.outgoing.sole.id)
        end
      end

      it 'records a rejected send on its existing private note and the fallback reply separately' do
        request = Captain::Messaging::Request.new(kind: 'flow', resource: 1, responding_to_message_id: responding_to_message.id)
        allow(Captain::Messaging::Intent).to receive(:take).and_return(request)
        service = instance_double(Captain::Messaging::SendService)
        allow(Captain::Messaging::SendService).to receive(:new).and_return(service)
        allow(service).to receive(:perform).and_return(Captain::Messaging::SendService::Result.new(
                                                         status: :denied, code: 'window_closed', message: I18n.t(
                                                           'captain.messaging.errors.window_closed', locale: account.locale
                                                         )
                                                       ))
        described_class.perform_now(conversation, assistant, responding_to_message.id)
        note = conversation.messages.where(private: true).sole
        expect(conversation.captain_decisions.count).to eq(2)
        expect(conversation.captain_decisions.find_by!(outcome: 'skipped')).to have_attributes(
          anchor_message_id: note.id, reason_code: 'messaging_window_closed', reason_text: note.content
        )
        expect(conversation.captain_decisions.find_by!(outcome: 'created').anchor_message).not_to be_private
        expect(note.push_event_data.to_json).not_to include('captain_decisions', 'decision_key')
      end
    end

    it 'records a completion candidate only after the final response is persisted' do
      account.enable_features!('captain_integration_v2')
      assistant.update!(config: assistant.config.merge('auto_resolve_mode' => 'evaluated', 'completion_signal_enabled' => true))
      create(:captain_inbox, inbox: inbox, captain_assistant: assistant)
      conversation.update!(ai_assignee: assistant)
      allow(mock_agent_runner_service).to receive(:generate_response).and_return(
        'response_parts' => v2_response_parts, 'probable_complete' => true, 'expects_customer_reply' => false
      )

      described_class.perform_now(conversation, assistant, responding_to_message.id)

      message = conversation.messages.where(private: false, message_type: :outgoing).sole
      state = conversation.reload.additional_attributes[Captain::Conversation::CompletionSignal::KEY]
      expect(state).to include('status' => 'pending', 'reply_id' => message.id, 'incoming_id' => responding_to_message.id)
    end

    it 'routes the v1 token handoff and appends routing to its existing note' do
      account.disable_features!(:captain_integration_v2)
      assistant.update!(config: assistant.config.merge('handoff_priority' => 'always'))
      allow(mock_llm_chat_service).to receive(:generate_response).and_return({ 'response' => 'conversation_handoff' })
      expect(Captain::HandoffRouter).to receive(:new).with(conversation: conversation, assistant: assistant).and_call_original
      described_class.perform_now(conversation, assistant, responding_to_message.id)
      expect(conversation.reload).to be_high
      expect(conversation.messages.where(private: true).last.content).to end_with(I18n.t('captain.notes.handoff_routing.priority_high'))
    end

    it 'routes the reply-limit handoff without running the model' do
      assistant.update!(config: assistant.config.merge('handoff_priority' => 'always'))
      allow(assistant).to receive(:reply_limit_reached?).with(conversation).and_return(true)
      expect(mock_llm_chat_service).not_to receive(:generate_response)
      expect(mock_agent_runner_service).not_to receive(:generate_response)
      expect(Captain::HandoffRouter).to receive(:new).with(conversation: conversation, assistant: assistant).and_call_original
      described_class.perform_now(conversation, assistant, responding_to_message.id)
      expect(conversation.reload).to be_high
      expect(conversation.messages.where(private: true).last.content).to end_with(I18n.t('captain.notes.handoff_routing.priority_high'))
      decision = conversation.captain_decisions.find_by!(trigger: 'reply_limit')
      expect(decision).to have_attributes(kind: 'handoff', anchor_message: conversation.messages.where(private: true).last,
                                          settings_snapshot: { 'max_replies_per_conversation' => assistant.max_replies })
      expect { described_class.perform_now(conversation, assistant, responding_to_message.id) }
        .not_to(change { conversation.captain_decisions.count })
    end

    it 'never runs the internal Copilot assistant against a customer conversation' do
      internal_assistant = Captain::Copilot::AssistantResolver.new(account: account).perform
      expect(mock_llm_chat_service).not_to receive(:generate_response)
      expect(mock_agent_runner_service).not_to receive(:generate_response)

      described_class.perform_now(conversation, internal_assistant, responding_to_message.id)

      expect(conversation.messages.outgoing).to be_empty
    end

    context 'with reply reservations' do
      let(:usage) { account.current_usage_period }

      before do
        account.enable_features!(:captain_integration_v2)
      end

      [false, true].each do |v2_enabled|
        it "discards the reply when a person takes a still-pending conversation during generation (V2=#{v2_enabled})" do
          account.disable_features!(:captain_integration_v2) unless v2_enabled
          agent = create(:user, account: account)
          generator = v2_enabled ? mock_agent_runner_service : mock_llm_chat_service
          allow(generator).to receive(:generate_response) do
            Conversation.find(conversation.id).update!(assignee: agent)
            { 'response' => 'This reply must be discarded' }
          end

          described_class.perform_now(conversation, assistant, responding_to_message.id)

          expect(conversation.reload).to have_attributes(status: 'pending', assignee: agent)
          expect(conversation.messages.outgoing).to be_empty
          expect(usage.reload.responses_consumed).to eq(0)
          expect(usage.ai_usage_reservations.where(released_at: nil)).to be_empty
        end
      end

      [:pending, :open].each do |status|
        it "discards a scheduled reply when a person is assigned before it runs (#{status}) without reserving usage" do
          agent = create(:user, account: account)
          Conversation.find(conversation.id).update!(assignee: agent, status: status)
          expect(account).not_to receive(:reserve_captain_ai_usage!)
          expect(mock_agent_runner_service).not_to receive(:generate_response)
          expect(mock_llm_chat_service).not_to receive(:generate_response)
          allow(Rails.logger).to receive(:info)
          expect(Rails.logger).to receive(:info).with(
            "[CAPTAIN][ResponseLifecycle] event=skipped reason=human_assignee conversation_id=#{conversation.id}"
          )

          described_class.perform_now(conversation, assistant, responding_to_message.id)

          expect(usage.reload.responses_consumed).to eq(0)
          expect(usage.ai_usage_reservations).to be_empty
          expect(conversation.messages.outgoing).to be_empty
        end
      end

      it 'reserves before generating and finishes on delivery' do
        expect(account).not_to receive(:release_captain_ai_usage!)
        allow(mock_agent_runner_service).to receive(:generate_response) do
          expect(usage.reload.responses_consumed).to eq(1)
          expect(usage.ai_usage_reservations.where(released_at: nil).count).to eq(1)
          { 'response' => 'Delivered', 'response_parts' => [{ 'text' => 'Delivered', 'citation_indexes' => [] }] }
        end

        described_class.perform_now(conversation, assistant, responding_to_message.id)

        expect(conversation.messages.outgoing.where(private: false).pluck(:content)).to eq(['Delivered'])
        decision = conversation.captain_decisions.sole
        expect(decision).to have_attributes(kind: 'reply', outcome: 'created', anchor_message_id: conversation.messages.outgoing.last.id,
                                            evidence: include('evaluated_through_message_id' => responding_to_message.id))
        expect(usage.reload.responses_consumed).to eq(1)
        expect(usage.ai_usage_reservations).to be_empty
      end

      it 'counts exactly one unit per delivered reply with multiple parts' do
        allow(mock_agent_runner_service).to receive(:generate_response).and_return(
          { 'response_parts' => [{ 'text' => 'First', 'citation_indexes' => [] }, { 'text' => 'Second', 'citation_indexes' => [] }] }
        )

        described_class.perform_now(conversation, assistant, responding_to_message.id)

        expect(conversation.messages.outgoing.where(private: false).count).to eq(1)
        expect(conversation.messages.outgoing.last.content).to include('First', 'Second')
        expect(usage.reload.responses_consumed).to eq(1)
        expect(usage.ai_usage_reservations).to be_empty
      end

      it 'reserves and delivers on Captain V1 too' do
        account.disable_features!(:captain_integration_v2)
        allow(mock_llm_chat_service).to receive(:generate_response) do
          expect(usage.reload.responses_consumed).to eq(1)
          { 'response' => 'Delivered V1' }
        end

        described_class.perform_now(conversation, assistant, responding_to_message.id)

        expect(conversation.messages.outgoing.where(private: false).pluck(:content)).to eq(['Delivered V1'])
        decision = conversation.captain_decisions.sole
        expect(decision).to have_attributes(kind: 'reply', outcome: 'created', anchor_message_id: conversation.messages.outgoing.last.id,
                                            evidence: include('evaluated_through_message_id' => responding_to_message.id))
        expect(usage.reload.responses_consumed).to eq(1)
        expect(usage.ai_usage_reservations).to be_empty
      end

      it 'does not reserve when the reply limit is reached' do
        allow(assistant).to receive(:reply_limit_reached?).with(conversation).and_return(true)
        expect(account).not_to receive(:reserve_captain_ai_usage!)
        expect(mock_agent_runner_service).not_to receive(:generate_response)

        described_class.perform_now(conversation, assistant, responding_to_message.id)

        expect(usage.reload.responses_consumed).to eq(0)
        expect(usage.ai_usage_reservations).to be_empty
        expect(conversation.reload).to be_open
      end

      it 'releases the reservation when the reply is discarded' do
        allow(mock_agent_runner_service).to receive(:response_discarded?).and_return(true)

        described_class.perform_now(conversation, assistant, responding_to_message.id)

        expect(usage.reload.responses_consumed).to eq(0)
        expect(usage.ai_usage_reservations.where(released_at: nil)).to be_empty
        expect(conversation.messages.outgoing).to be_empty
      end

      it 'leaves no open reservation when a newer customer message discards the reply' do
        job = described_class.new(conversation, assistant, responding_to_message.id)
        expect(account).not_to receive(:finish_captain_ai_usage!)
        allow(job).to receive(:process_response).and_wrap_original do |original|
          create(:message, account: account, conversation: conversation, message_type: :incoming, content: 'Another question')
          original.call
        end

        job.perform_now

        expect(usage.reload.responses_consumed).to eq(0)
        expect(usage.ai_usage_reservations.where(released_at: nil)).to be_empty
        expect(conversation.messages.outgoing).to be_empty
      end

      it 'releases it on handoff' do
        allow(mock_agent_runner_service).to receive(:generate_response).and_return(
          { 'response' => 'conversation_handoff', 'handoff_tool_called' => true }
        )

        described_class.perform_now(conversation, assistant, responding_to_message.id)

        expect(usage.reload.responses_consumed).to eq(0)
        expect(usage.ai_usage_reservations.where(released_at: nil)).to be_empty
        expect(conversation.reload).to be_open
      end

      it 'releases it on error' do
        allow(mock_agent_runner_service).to receive(:generate_response).and_raise(StandardError, 'generation failed')

        described_class.perform_now(conversation, assistant, responding_to_message.id)

        expect(usage.reload.responses_consumed).to eq(0)
        expect(usage.ai_usage_reservations.where(released_at: nil)).to be_empty
        expect(conversation.reload).to be_open
      end

      it 'uses a new reservation on retry after releasing the failed attempt' do
        reservation_ids = []
        allow(account).to receive(:reserve_captain_ai_usage!).and_wrap_original do |original, **arguments|
          reservation_ids << arguments.fetch(:reservation_id)
          original.call(**arguments)
        end
        allow(mock_agent_runner_service).to receive(:generate_response).and_return(
          { 'error_transient' => true, 'error_reason' => 'ruby_llm_rate_limit_error' },
          { 'response_parts' => v2_response_parts }
        )
        described_class.perform_now(conversation, assistant, responding_to_message.id)
        expect(usage.reload.responses_consumed).to eq(0)
        expect(usage.ai_usage_reservations.where(released_at: nil)).to be_empty
        retry_job = described_class.new(conversation, assistant, responding_to_message.id)
        retry_job.executions = 1

        retry_job.perform_now

        expect(reservation_ids.size).to eq(2)
        expect(reservation_ids.uniq.size).to eq(2)
        expect(reservation_ids).to all(match(/\Acaptain-reply-#{conversation.id}-[0-9a-f-]{36}\z/))
        expect(usage.reload.responses_consumed).to eq(1)
        expect(usage.ai_usage_reservations.where(released_at: nil)).to be_empty
      end

      it 'still turns typing off and clears Current.executed_by when releasing fails' do
        allow(mock_agent_runner_service).to receive(:response_discarded?).and_return(true)
        allow(account).to receive(:release_captain_ai_usage!).and_raise(StandardError, 'release failed')
        allow(Rails.configuration.dispatcher).to receive(:dispatch).and_call_original

        expect do
          described_class.perform_now(conversation, assistant, responding_to_message.id)
        end.to raise_error(StandardError, 'release failed')

        expect(Rails.configuration.dispatcher).to have_received(:dispatch).with(
          Events::Types::CONVERSATION_TYPING_OFF, kind_of(Time), conversation: conversation, user: assistant, is_private: false
        )
        expect(Current.executed_by).to be_nil
      end

      it 'clears Current.executed_by even if turning typing off fails' do
        allow(mock_agent_runner_service).to receive(:response_discarded?).and_return(true)
        allow(Rails.configuration.dispatcher).to receive(:dispatch).and_call_original
        allow(Rails.configuration.dispatcher).to receive(:dispatch).with(
          Events::Types::CONVERSATION_TYPING_OFF, kind_of(Time), anything
        ).and_raise(StandardError, 'typing failed')

        expect do
          described_class.perform_now(conversation, assistant, responding_to_message.id)
        end.to raise_error(StandardError, 'typing failed')

        expect(Current.executed_by).to be_nil
        expect(usage.reload.responses_consumed).to eq(0)
        expect(usage.ai_usage_reservations.where(released_at: nil)).to be_empty
      end

      it 'does not meter an account without a plan' do
        account.update_columns(plan_id: nil, plan_started_at: nil) # rubocop:disable Rails/SkipsModelValidations
        account.reload

        expect do
          described_class.perform_now(conversation, assistant, responding_to_message.id)
        end.not_to change(AiUsageReservation, :count)

        expect(conversation.messages.outgoing.where(private: false).count).to eq(1)
        expect(account.current_usage_period).to be_nil
      end

      context 'with an exhausted plan pool' do
        before { usage.update!(responses_consumed: 100) }

        it 'hands off by quota when plan and extra are both empty' do
          create(:captain_inbox, captain_assistant: assistant, inbox: inbox)
          inbox.reload
          expect(mock_agent_runner_service).not_to receive(:generate_response)
          expect(Captain::ConversationEvents).to receive(:handed_off).with(
            conversation: conversation, assistant: assistant, source: 'usage_limit', reason_category: :usage_limit, at: kind_of(Time)
          ).and_call_original

          described_class.perform_now(conversation, assistant, responding_to_message.id)

          expect(conversation.reload).to be_open
          expect(conversation.messages.where(private: true).pluck(:content)).to eq(
            [I18n.t('captain.notes.unavailable.quota_exhausted', assistant: assistant.name, locale: account.locale)]
          )
          expect(usage.reload.responses_consumed).to eq(100)
          expect(usage.ai_usage_reservations).to be_empty
        end
      end

      context 'with an exhausted plan pool and one extra unit' do
        before { usage.update!(responses_consumed: 100) }

        let!(:extra) do
          account.grant_extra_balance!(bucket: :captain_responses, units: 1, source: :courtesy, expires_at: 1.day.from_now)
        end

        it 'consumes one extra unit when the plan pool is empty' do
          described_class.perform_now(conversation, assistant, responding_to_message.id)

          expect(extra.reload.units_remaining).to eq(0)
          expect(usage.reload.responses_consumed).to eq(100)
          expect(conversation.messages.outgoing.where(private: false).count).to eq(1)
          expect(usage.ai_usage_reservations).to be_empty
        end

        [false, true].each do |v2|
          it "records the extra unit on the usage ledger for Captain V#{v2 ? 2 : 1}" do
            account.disable_features!(:captain_integration_v2) unless v2
            generation_service = v2 ? mock_agent_runner_service : mock_llm_chat_service
            allow(generation_service).to receive(:generate_response) do
              Llm::UsageContext.record_operation(model: 'gpt-4.1-mini', provider: 'openai', response: nil, status: 'ok')
              { 'response' => 'Delivered', 'response_parts' => [{ 'text' => 'Delivered', 'citation_indexes' => [] }] }
            end

            described_class.perform_now(conversation, assistant, responding_to_message.id)

            expect(AiUsageEvent.find_by!(account: account, feature: v2 ? 'captain_reply' : 'assistant')).to have_attributes(extra_units: 1)
            expect(extra.reload.units_remaining).to eq(0)
          end
        end

        it 'refunds the extra unit when the reply is discarded' do
          allow(mock_agent_runner_service).to receive(:response_discarded?).and_return(true)

          described_class.perform_now(conversation, assistant, responding_to_message.id)

          expect(extra.reload.units_remaining).to eq(1)
          expect(usage.reload.responses_consumed).to eq(100)
          expect(usage.ai_usage_reservations.where(released_at: nil)).to be_empty
        end
      end

      [80, 100].each do |threshold|
        it "keeps the #{threshold} percent plan usage warning on reservation" do
          usage.update!(responses_consumed: threshold - 1)

          expect do
            described_class.perform_now(conversation, assistant, responding_to_message.id)
          end.to have_enqueued_job(Captain::UsageLimitWarningJob).with(usage, :responses, threshold, threshold, 100)

          expect(usage.reload.responses_consumed).to eq(threshold)
          expect(usage.ai_usage_reservations).to be_empty
        end
      end

      it 'can retry the same Sidekiq payload after a transient attempt was released' do
        payload = described_class.new(conversation, assistant, responding_to_message.id).serialize
        reservation_ids = []
        allow(mock_agent_runner_service).to receive(:generate_response) do
          reservation_ids << Llm::UsageContext.current.fetch(:reservation_id)
          if reservation_ids.size == 1
            { 'error_transient' => true, 'error_reason' => 'ruby_llm_rate_limit_error' }
          else
            { 'response_parts' => v2_response_parts }
          end
        end
        allow(Rails.configuration.dispatcher).to receive(:dispatch).and_call_original
        off_calls = 0
        allow(Rails.configuration.dispatcher).to receive(:dispatch).with(
          Events::Types::CONVERSATION_TYPING_OFF, kind_of(Time), anything
        ).and_wrap_original do |original, *arguments|
          off_calls += 1
          raise StandardError, 'typing temporarily failed' if off_calls == 1

          original.call(*arguments)
        end

        expect { described_class.execute(payload) }.to raise_error(StandardError, 'typing temporarily failed')
        expect(usage.ai_usage_reservations.where(released_at: nil)).to be_empty

        described_class.execute(payload)

        expect(reservation_ids.uniq).to eq(reservation_ids).and have_attributes(size: 2)
        expect(conversation.reload).to be_pending
        expect(conversation.messages.outgoing.where(private: false).pluck(:content)).to eq(['Hey, welcome to Captain V2'])
        expect(usage.reload.responses_consumed).to eq(1)
        expect(usage.ai_usage_reservations.where(released_at: nil)).to be_empty
      end
    end

    context 'with transient generation failures' do
      let(:transient_response) do
        { 'response' => 'conversation_handoff', 'error' => true, 'error_transient' => true,
          'error_reason' => 'ruby_llm_rate_limit_error', 'handoff_tool_called' => false }
      end

      before do
        account.enable_features!(:captain_integration_v2)
        allow(mock_agent_runner_service).to receive(:generate_response).and_return(transient_response)
        allow(Rails.logger).to receive(:info).and_call_original
        allow(Captain::ConversationEvents).to receive(:response_failed).and_call_original
        allow(Captain::ConversationEvents).to receive(:handed_off).and_call_original
      end

      after { Captain::Assistant::TransientErrors.reset!(conversation.id) }

      it 'schedules a retry in 5 seconds on the first transient failure and sends nothing to the customer' do
        freeze_time do
          expect do
            described_class.perform_now(conversation, assistant, responding_to_message.id)
          end.to have_enqueued_job(described_class).with(conversation, assistant, responding_to_message.id).at(5.seconds.from_now)
          expect(conversation.messages.outgoing).to be_empty
          expect(conversation.reload).to be_pending
          expect(account.reload.usage_limits[:captain][:responses][:consumed]).to eq(0)
          expect(Captain::ConversationEvents).not_to have_received(:response_failed)
        end
      end

      it 'schedules a retry in 20 seconds on the second transient failure' do
        freeze_time do
          job = described_class.new(conversation, assistant, responding_to_message.id)
          job.executions = 1

          expect { job.perform_now }.to have_enqueued_job(described_class).at(20.seconds.from_now)
          expect(conversation.messages.outgoing).to be_empty
        end
      end

      it 'hands off once after the third transient failure' do
        freeze_time do
          described_class.perform_now(conversation, assistant, responding_to_message.id)
          travel 5.seconds
          perform_enqueued_jobs(only: described_class, at: Time.current)
          travel 20.seconds
          perform_enqueued_jobs(only: described_class, at: Time.current)

          expect(conversation.messages.where(sender: assistant, private: false).pluck(:content)).to eq(
            [I18n.t('conversations.captain.handoff', locale: account.locale)]
          )
          expect(conversation.messages.where(private: true).sole.content_attributes['captain_handoff']).to eq(
            'reason_category' => 'tool_failure', 'source' => 'generation_failure'
          )
          expect(conversation.reload).to be_open
          expect(Captain::ConversationEvents).to have_received(:response_failed)
            .with(conversation: conversation, assistant: assistant, reason: 'ruby_llm_rate_limit_error', at: kind_of(Time)).once
          expect(Captain::ConversationEvents).to have_received(:handed_off)
            .with(conversation: conversation, assistant: assistant, source: 'generation_failure',
                  reason_category: :tool_failure, at: kind_of(Time)).once
          expect(Rails.logger).to have_received(:info).with(include('event=generation_retry_exhausted attempts=3'))
          expect(enqueued_jobs.select { |queued| queued[:job] == described_class }).to be_empty
        end
      end

      it 'keeps the out of office notice after an exhausted transient failure' do
        inbox.update!(working_hours_enabled: true, out_of_office_message: 'We are currently closed.')
        inbox.working_hours.find_by(day_of_week: Time.current.in_time_zone(inbox.timezone).wday)
             .update!(closed_all_day: true, open_all_day: false)
        job = described_class.new(conversation, assistant, responding_to_message.id)
        job.executions = 2
        job.perform_now

        expect(conversation.messages.where(sender: assistant, private: false).count).to eq(0)
        expect(conversation.messages.template.pluck(:content)).to eq(['We are currently closed.'])
        expect(conversation.messages.where(private: true).sole.content_attributes['captain_handoff']).to eq(
          'reason_category' => 'tool_failure', 'source' => 'generation_failure'
        )
      end

      it 'turns typing off between retry attempts and clears the execution context' do
        allow(Rails.configuration.dispatcher).to receive(:dispatch).and_call_original
        described_class.perform_now(conversation, assistant, responding_to_message.id)

        expect(Rails.configuration.dispatcher).to have_received(:dispatch).with(
          Events::Types::CONVERSATION_TYPING_OFF, kind_of(Time), conversation: conversation, user: assistant, is_private: false
        ).once
        expect(Current.executed_by).to be_nil
      end

      it 'does not retry an attempt that took longer than 45 seconds' do
        allow(Process).to receive(:clock_gettime).and_call_original
        allow(Process).to receive(:clock_gettime).with(Process::CLOCK_MONOTONIC).and_return(100.0)
        allow(mock_agent_runner_service).to receive(:generate_response) do
          allow(Process).to receive(:clock_gettime).with(Process::CLOCK_MONOTONIC).and_return(145.01)
          transient_response
        end
        expect(ChatwootExceptionTracker).not_to receive(:new)

        expect do
          described_class.perform_now(conversation, assistant, responding_to_message.id)
        end.not_to have_enqueued_job(described_class)
        expect(conversation.reload).to be_open
        expect(Captain::ConversationEvents).to have_received(:response_failed).once
        expect(Rails.logger).to have_received(:info).with(include('cause=slow_attempt'))
        expect(Rails.logger).to have_received(:info).with(include('event=generation_retry_exhausted attempts=1'))
      end

      it 'retries an attempt that took exactly 45 seconds' do
        allow(Process).to receive(:clock_gettime).and_call_original
        allow(Process).to receive(:clock_gettime).with(Process::CLOCK_MONOTONIC).and_return(100.0)
        allow(mock_agent_runner_service).to receive(:generate_response) do
          allow(Process).to receive(:clock_gettime).with(Process::CLOCK_MONOTONIC).and_return(145.0)
          transient_response
        end

        expect do
          described_class.perform_now(conversation, assistant, responding_to_message.id)
        end.to have_enqueued_job(described_class)
      end

      it 'clears a stale side-effect mark at the start of perform' do
        account.disable_features!(:captain_integration_v2)
        Captain::Assistant::TransientErrors.mark_side_effect!(conversation.id)
        allow(mock_llm_chat_service).to receive(:generate_response).and_raise(Faraday::TimeoutError)

        expect do
          described_class.perform_now(conversation, assistant, responding_to_message.id)
        end.to have_enqueued_job(described_class)
        expect(conversation.reload).to be_pending
      end

      it 'replies normally when the second attempt succeeds and logs the recovery' do
        freeze_time do
          described_class.perform_now(conversation, assistant, responding_to_message.id)
          allow(mock_agent_runner_service).to receive(:generate_response).and_return('response' => 'Recovered response')
          travel 5.seconds
          perform_enqueued_jobs(only: described_class, at: Time.current)

          expect(conversation.messages.outgoing.pluck(:content)).to eq(['Recovered response'])
          expect(conversation.reload).to be_pending
          expect(account.reload.usage_limits[:captain][:responses][:consumed]).to eq(1)
          expect(Captain::ConversationEvents).not_to have_received(:response_failed)
          expect(Captain::ConversationEvents).not_to have_received(:handed_off)
          expect(Rails.logger).to have_received(:info).with(include('event=generation_retry_recovered attempts=2'))
        end
      end

      it 'does not retry a non-transient failure' do
        allow(mock_agent_runner_service).to receive(:generate_response).and_raise(ArgumentError)

        expect do
          described_class.perform_now(conversation, assistant, responding_to_message.id)
        end.not_to have_enqueued_job(described_class)
        expect(conversation.reload).to be_open
      end

      it 'does not retry when a side-effect tool ran in the failed attempt' do
        allow(mock_agent_runner_service).to receive(:generate_response) do
          Captain::Assistant::TransientErrors.mark_side_effect!(conversation.id)
          raise Faraday::TimeoutError
        end

        expect do
          described_class.perform_now(conversation, assistant, responding_to_message.id)
        end.not_to have_enqueued_job(described_class)
        expect(conversation.reload).to be_open
      end

      it 'does nothing on retry when a human replied meanwhile' do
        freeze_time do
          described_class.perform_now(conversation, assistant, responding_to_message.id)
          conversation.update!(status: :open)
          create(:message, conversation: conversation, sender: create(:user, account: account),
                           message_type: :outgoing, content: 'Human response')
          travel 5.seconds
          perform_enqueued_jobs(only: described_class, at: Time.current)

          expect(mock_agent_runner_service).to have_received(:generate_response).once
          expect(conversation.messages.where(sender: assistant)).to be_empty
        end
      end

      it 'does nothing on retry when a newer customer message arrived' do
        freeze_time do
          described_class.perform_now(conversation, assistant, responding_to_message.id)
          create(:message, account: account, conversation: conversation, message_type: :incoming, content: 'New question')
          travel 5.seconds
          perform_enqueued_jobs(only: described_class, at: Time.current)

          expect(mock_agent_runner_service).to have_received(:generate_response).once
          expect(conversation.messages.outgoing).to be_empty
        end
      end

      it 'emits response_failed only when attempts are exhausted' do
        freeze_time do
          described_class.perform_now(conversation, assistant, responding_to_message.id)
          travel 5.seconds
          perform_enqueued_jobs(only: described_class, at: Time.current)
          expect(Captain::ConversationEvents).not_to have_received(:response_failed)
          travel 20.seconds
          perform_enqueued_jobs(only: described_class, at: Time.current)
          expect(Captain::ConversationEvents).to have_received(:response_failed).once
        end
      end
    end

    [false, true].each do |v2_enabled|
      context "with scheduled bursts and Captain V2 enabled: #{v2_enabled}" do
        before do
          if v2_enabled
            account.enable_features!(:captain_integration_v2)
          else
            account.disable_features!(:captain_integration_v2)
          end
          allow(responding_to_message.inbox).to receive(:captain_assistant).and_return(assistant)
        end

        it 'executes three scheduled jobs in order and publishes only the last response' do
          freeze_time do
            Captain::Conversation::ResponseSchedulerService.new(message: responding_to_message).perform
            travel 1.second
            second_message = create(:message, account: account, conversation: conversation, content: 'Second', message_type: :incoming)
            allow(second_message.inbox).to receive(:captain_assistant).and_return(assistant)
            Captain::Conversation::ResponseSchedulerService.new(message: second_message).perform
            travel 1.second
            last_message = create(:message, account: account, conversation: conversation, content: 'Last', message_type: :incoming)
            allow(last_message.inbox).to receive(:captain_assistant).and_return(assistant)
            Captain::Conversation::ResponseSchedulerService.new(message: last_message).perform

            expect(enqueued_jobs.count { |job| job[:job] == described_class }).to eq(3)
            travel 4.seconds
            perform_enqueued_jobs(only: described_class, at: Time.current)
            expect(conversation.messages.outgoing.count).to eq(0)
            travel 1.second
            perform_enqueued_jobs(only: described_class, at: Time.current)
            expect(conversation.messages.outgoing.count).to eq(0)
            travel 1.second
            perform_enqueued_jobs(only: described_class, at: Time.current)

            expect(conversation.messages.where(sender: assistant, private: false, message_type: :outgoing).count).to eq(1)
            expect(account.reload.usage_limits[:captain][:responses][:consumed]).to eq(1)
            generator = v2_enabled ? mock_agent_runner_service : mock_llm_chat_service
            expect(generator).to have_received(:generate_response).with(
              message_history: [
                { content: 'Hello', role: 'user' },
                { content: 'Second', role: 'user' },
                { content: 'Last', role: 'user' }
              ]
            ).once
            expected_response = v2_enabled ? 'Hey, welcome to Captain V2' : 'Hey, welcome to Captain Specs'
            expect(conversation.messages.outgoing.last.content).to eq(expected_response)
          end
        end

        it 'does not generate or charge when a newer message arrives during the wait' do
          create(:message, account: account, conversation: conversation, content: 'New context', message_type: :incoming)

          expect(mock_llm_chat_service).not_to receive(:generate_response)
          expect(mock_agent_runner_service).not_to receive(:generate_response)

          described_class.perform_now(conversation, assistant, responding_to_message.id)

          expect(conversation.messages.outgoing.count).to eq(0)
          expect(account.reload.usage_limits[:captain][:responses][:consumed]).to eq(0)
        end

        it 'does not generate after a human takes over during the wait' do
          conversation.update!(ai_assignee: assistant)
          agent = create(:user, account: account)
          Conversations::AssignmentService.new(conversation: conversation, assignee_id: agent.id).perform

          expect(mock_llm_chat_service).not_to receive(:generate_response)
          expect(mock_agent_runner_service).not_to receive(:generate_response)

          described_class.perform_now(conversation, assistant, responding_to_message.id)

          expect(conversation.reload.status).to eq('open')
          expect(conversation.messages.outgoing.count).to eq(0)
        end

        it 'preserves the assignment boundary while waiting' do
          conversation.update!(additional_attributes: { captain_assignment_message_id: responding_to_message.id })

          expect(mock_llm_chat_service).not_to receive(:generate_response)
          expect(mock_agent_runner_service).not_to receive(:generate_response)

          described_class.perform_now(conversation, assistant, responding_to_message.id)

          expect(conversation.messages.outgoing.count).to eq(0)
        end

        it 'allows only the explicitly scheduled reassignment message past the assignment boundary' do
          conversation.update!(additional_attributes: {
                                 captain_assignment_message_id: responding_to_message.id,
                                 captain_assignment_response_message_id: responding_to_message.id
                               })

          described_class.perform_now(conversation.reload, assistant, responding_to_message.id)

          expect(conversation.messages.where(sender: assistant, private: false, message_type: :outgoing).count).to eq(1)
        end

        it 'discards the reassignment response when a newer customer message arrives and answers only the newer message' do
          conversation.update!(additional_attributes: {
                                 captain_assignment_message_id: responding_to_message.id,
                                 captain_assignment_response_message_id: responding_to_message.id
                               })
          newer_message = create(:message, account: account, conversation: conversation, content: 'New context', message_type: :incoming)

          described_class.perform_now(conversation.reload, assistant, responding_to_message.id)
          expect(conversation.messages.where(sender: assistant, private: false, message_type: :outgoing)).to be_empty

          described_class.perform_now(conversation.reload, assistant, newer_message.id)

          expect(conversation.messages.where(sender: assistant, private: false, message_type: :outgoing).count).to eq(1)
          generator = v2_enabled ? mock_agent_runner_service : mock_llm_chat_service
          expect(generator).to have_received(:generate_response).once
        end
      end
    end

    context 'when captain_v2 is disabled' do
      before do
        allow(account).to receive(:feature_enabled?).and_return(false)
        allow(account).to receive(:feature_enabled?).with('captain_integration_v2').and_return(false)
      end

      it 'uses Captain::Llm::AssistantChatService' do
        expect(Captain::Llm::AssistantChatService).to receive(:new).with(
          assistant: assistant, conversation: conversation, message_id: nil
        )
        expect(Captain::Assistant::AgentRunnerService).not_to receive(:new)

        described_class.perform_now(conversation, assistant)
        expect(conversation.messages.last.content).to eq('Hey, welcome to Captain Specs')
      end

      it 'generates and processes response' do
        allow(Rails.configuration.dispatcher).to receive(:dispatch).and_call_original

        described_class.perform_now(conversation, assistant)
        expect(Rails.configuration.dispatcher).to have_received(:dispatch).with(
          Events::Types::CONVERSATION_TYPING_ON, kind_of(Time),
          conversation: conversation, user: assistant, is_private: false
        ).once
        expect(Rails.configuration.dispatcher).to have_received(:dispatch).with(
          Events::Types::CONVERSATION_TYPING_OFF, kind_of(Time),
          conversation: conversation, user: assistant, is_private: false
        ).once
        expect(conversation.messages.count).to eq(2)
        expect(conversation.messages.outgoing.count).to eq(1)
        expect(conversation.messages.last.content).to eq('Hey, welcome to Captain Specs')
      end

      it 'does not emit captain lifecycle events' do
        expect(Captain::ConversationEvents).not_to receive(:response_completed)

        described_class.perform_now(conversation, assistant)
      end

      it 'keeps the default message history limited to public chat messages' do
        create(
          :message,
          conversation: conversation,
          message_type: :activity,
          content: 'Conversation was marked resolved',
          content_attributes: { activity: { type: 'conversation_status_changed', status: 'resolved' } }
        )
        create(:message, account: account, conversation: conversation, content: 'Private note', message_type: :outgoing, private: true)

        expect(mock_llm_chat_service).to receive(:generate_response).with(
          message_history: [{ content: 'Hello', role: 'user' }]
        ).and_return({ 'response' => 'Hey, welcome to Captain Specs' })

        described_class.perform_now(conversation, assistant)
      end

      it 'increments usage response' do
        described_class.perform_now(conversation, assistant)
        account.reload
        expect(account.usage_limits[:captain][:responses][:consumed]).to eq(1)
      end

      it 'turns typing off after generation raises' do
        allow(mock_llm_chat_service).to receive(:generate_response).and_raise(StandardError, 'LLM unavailable')
        allow(Rails.configuration.dispatcher).to receive(:dispatch).and_call_original

        described_class.perform_now(conversation, assistant)
        expect(Rails.configuration.dispatcher).to have_received(:dispatch).with(
          Events::Types::CONVERSATION_TYPING_OFF, kind_of(Time),
          conversation: conversation, user: assistant, is_private: false
        ).once
      end

      it 'keeps customer response metering independent of all playground limits' do
        account.plan.update!(captain_daily_tests: 0)
        expect(Captain::Playground::Usage).not_to receive(:new)
        described_class.perform_now(conversation, assistant)
        expect(captain_responses_used(account)).to eq(1)
      end

      it 'does not create a captain session' do
        expect do
          described_class.perform_now(conversation, assistant)
        end.not_to change(Captain::AgentSession, :count)
      end

      it 'does not run the action classifier when the classifier feature is disabled' do
        expect(Captain::Llm::AssistantActionClassifierService).not_to receive(:new)

        described_class.perform_now(conversation, assistant)

        expect(conversation.messages.last.content).to eq('Hey, welcome to Captain Specs')
      end

      it 'does not run the false promise harness when the account setting is disabled' do
        expect(Captain::Llm::AssistantFalsePromiseService).not_to receive(:new)

        described_class.perform_now(conversation, assistant)

        expect(conversation.messages.last.content).to eq('Hey, welcome to Captain Specs')
      end

      context 'when false promise harness is enabled in account settings' do
        before do
          account.update!(settings: account.settings.merge('captain_false_promise_harness_enabled' => true))
        end

        it 'sends the original response when the detector marks it safe' do
          expect(mock_false_promise_service).to receive(:detect).with(
            message_history: [{ content: 'Hello', role: 'user' }],
            assistant_response: 'Hey, welcome to Captain Specs'
          ).and_return({
                         'decision' => 'safe',
                         'reason' => 'safe_response',
                         'model' => assistant_model
                       })

          described_class.perform_now(conversation, assistant)

          expect(conversation.reload.status).to eq('pending')
          expect(conversation.messages.outgoing.last.content).to eq('Hey, welcome to Captain Specs')
          expect(account.reload.usage_limits[:captain][:responses][:consumed]).to eq(1)
        end

        it 'regenerates future-work promises through the V1 assistant chat service' do
          allow(mock_llm_chat_service).to receive(:generate_response)
            .and_return(
              { 'response' => 'Let me check the documentation and get back to you.' },
              { 'response' => 'Could you share the exact error message you see?' }
            )
          allow(mock_false_promise_service).to receive(:detect)
            .and_return(
              {
                'decision' => 'future_work_promise',
                'reason' => 'future_check_or_investigation',
                'model' => assistant_model
              },
              {
                'decision' => 'safe',
                'reason' => 'asks_user_to_check_or_provide_info',
                'model' => assistant_model
              }
            )

          described_class.perform_now(conversation, assistant)

          expect(conversation.reload.status).to eq('pending')
          expect(conversation.messages.outgoing.last.content).to eq('Could you share the exact error message you see?')
          expect(account.reload.usage_limits[:captain][:responses][:consumed]).to eq(1)
          expect(mock_llm_chat_service).to have_received(:generate_response).with(
            message_history: [{ content: 'Hello', role: 'user' }]
          )
          expect(mock_llm_chat_service).to have_received(:generate_response).with(
            message_history: [
              { content: 'Hello', role: 'user' },
              { role: 'assistant', content: 'Let me check the documentation and get back to you.' }
            ],
            additional_message: Captain::Conversation::V1FalsePromiseHandler::FUTURE_PROMISE_REPAIR_INSTRUCTION
          )
        end

        it 'hands off instead of sending the unsafe draft when repair generation fails' do
          allow(mock_llm_chat_service).to receive(:generate_response)
            .and_return({ 'response' => 'Let me check and get back to you.' })
          allow(mock_llm_chat_service).to receive(:generate_response)
            .with(
              message_history: [
                { content: 'Hello', role: 'user' },
                { role: 'assistant', content: 'Let me check and get back to you.' }
              ],
              additional_message: Captain::Conversation::V1FalsePromiseHandler::FUTURE_PROMISE_REPAIR_INSTRUCTION
            ).and_raise(StandardError, 'repair timeout')
          allow(mock_false_promise_service).to receive(:detect).and_return({
                                                                             'decision' => 'future_work_promise',
                                                                             'reason' => 'future_check_or_investigation',
                                                                             'model' => assistant_model
                                                                           })

          described_class.perform_now(conversation, assistant)

          expect(conversation.reload.status).to eq('open')
          expect(conversation.messages.outgoing.where(private: false).last.content).to eq(I18n.t('conversations.captain.handoff'))
          expect(conversation.messages.outgoing.pluck(:content)).not_to include('Let me check and get back to you.')
          expect(account.reload.usage_limits[:captain][:responses][:consumed]).to eq(0)
        end

        it 'hands off instead of sending an unverified repair when repair verification is inconclusive' do
          allow(mock_llm_chat_service).to receive(:generate_response)
            .and_return(
              { 'response' => 'Let me check and get back to you.' },
              { 'response' => 'Could you share the exact error message you see?' }
            )
          allow(mock_false_promise_service).to receive(:detect)
            .and_return(
              {
                'decision' => 'future_work_promise',
                'reason' => 'future_check_or_investigation',
                'model' => assistant_model
              },
              {
                'decision' => nil,
                'reason' => nil,
                'error' => 'verification timeout',
                'model' => assistant_model
              }
            )

          described_class.perform_now(conversation, assistant)

          expect(conversation.reload.status).to eq('open')
          expect(conversation.messages.outgoing.where(private: false).last.content).to eq(I18n.t('conversations.captain.handoff'))
          expect(conversation.messages.outgoing.pluck(:content)).not_to include('Could you share the exact error message you see?')
          expect(account.reload.usage_limits[:captain][:responses][:consumed]).to eq(0)
        end

        it 'hands off when the regenerated response still contains a future-work promise' do
          allow(mock_llm_chat_service).to receive(:generate_response)
            .and_return(
              { 'response' => 'Let me check and get back to you.' },
              { 'response' => 'I will monitor this and update you later.' }
            )
          allow(mock_false_promise_service).to receive(:detect).and_return({
                                                                             'decision' => 'future_work_promise',
                                                                             'reason' => 'future_check_or_investigation',
                                                                             'model' => assistant_model
                                                                           })

          described_class.perform_now(conversation, assistant)

          expect(conversation.reload.status).to eq('open')
          expect(conversation.messages.outgoing.where(private: false).last.content).to eq(I18n.t('conversations.captain.handoff'))
          expect(account.reload.usage_limits[:captain][:responses][:consumed]).to eq(0)
        end

        it 'skips the false promise harness when the action classifier already requested handoff' do
          allow(account).to receive(:feature_enabled?).and_return(false)
          allow(account).to receive(:feature_enabled?).with('captain_integration_v2').and_return(false)
          allow(account).to receive(:feature_enabled?).with('captain_v1_action_classifier').and_return(true)
          allow(mock_action_classifier_service).to receive(:classify).and_return({
                                                                                   'action' => 'handoff',
                                                                                   'action_reason' => 'explicit_human_request',
                                                                                   'model' => 'gpt-5.2'
                                                                                 })

          expect(Captain::Llm::AssistantFalsePromiseService).not_to receive(:new)

          described_class.perform_now(conversation, assistant)

          expect(conversation.reload.status).to eq('open')
          expect(conversation.messages.outgoing.where(private: false).last.content).to eq(I18n.t('conversations.captain.handoff'))
        end
      end

      context 'when V1 action classifier is enabled' do
        before do
          allow(account).to receive(:feature_enabled?).and_return(false)
          allow(account).to receive(:feature_enabled?).with('captain_integration_v2').and_return(false)
          allow(account).to receive(:feature_enabled?).with('captain_v1_action_classifier').and_return(true)
        end

        it 'keeps the conversation pending when the classifier returns continue' do
          expect(Captain::Llm::AssistantActionClassifierService).to receive(:new).with(
            assistant: assistant,
            conversation: conversation,
            message_id: nil
          ).and_return(mock_action_classifier_service)
          expect(mock_action_classifier_service).to receive(:classify).with(
            message_history: [{ content: 'Hello', role: 'user' }],
            assistant_response: 'Hey, welcome to Captain Specs'
          ).and_return({
                         'action' => 'continue',
                         'action_reason' => 'general_product_question',
                         'model' => 'gpt-5.2'
                       })

          described_class.perform_now(conversation, assistant)

          expect(conversation.reload.status).to eq('pending')
          expect(conversation.messages.outgoing.last.content).to eq('Hey, welcome to Captain Specs')
          expect(account.reload.usage_limits[:captain][:responses][:consumed]).to eq(1)
        end

        it 'hands off without incrementing response usage when the classifier returns handoff' do
          allow(mock_action_classifier_service).to receive(:classify).and_return({
                                                                                   'action' => 'handoff',
                                                                                   'action_reason' => 'explicit_human_request',
                                                                                   'model' => 'gpt-5.2'
                                                                                 })

          described_class.perform_now(conversation, assistant)

          expect(conversation.reload.status).to eq('open')
          expect(conversation.messages.outgoing.where(private: false).last.content).to eq(I18n.t('conversations.captain.handoff'))
          expect(account.reload.usage_limits[:captain][:responses][:consumed]).to eq(0)
        end

        it 'skips the classifier when the legacy handoff token is returned' do
          allow(mock_llm_chat_service).to receive(:generate_response).and_return({ 'response' => 'conversation_handoff' })
          expect(Captain::Llm::AssistantActionClassifierService).not_to receive(:new)

          described_class.perform_now(conversation, assistant)

          expect(conversation.reload.status).to eq('open')
          expect(conversation.messages.outgoing.where(private: false).last.content).to eq(I18n.t('conversations.captain.handoff'))
        end

        it 'falls back to the assistant response when the classifier fails' do
          error = StandardError.new('classifier unavailable')
          allow(mock_action_classifier_service).to receive(:classify).and_raise(error)
          allow(ChatwootExceptionTracker).to receive(:new).and_call_original

          described_class.perform_now(conversation, assistant)

          expect(ChatwootExceptionTracker).to have_received(:new).with(error, account: account)
          expect(conversation.reload.status).to eq('pending')
          expect(conversation.messages.outgoing.last.content).to eq('Hey, welcome to Captain Specs')
          expect(account.reload.usage_limits[:captain][:responses][:consumed]).to eq(1)
        end

        it 'falls back to the assistant response when the classifier returns an invalid action' do
          allow(mock_action_classifier_service).to receive(:classify).and_return({
                                                                                   'action' => nil,
                                                                                   'error' => 'invalid_classifier_response'
                                                                                 })

          described_class.perform_now(conversation, assistant)

          expect(conversation.reload.status).to eq('pending')
          expect(conversation.messages.outgoing.last.content).to eq('Hey, welcome to Captain Specs')
          expect(account.reload.usage_limits[:captain][:responses][:consumed]).to eq(1)
        end

        it 'skips the classifier when the conversation is no longer pending after response generation' do
          allow(mock_llm_chat_service).to receive(:generate_response) do
            conversation.open!
            { 'response' => 'Hey, welcome to Captain Specs' }
          end

          expect(Captain::Llm::AssistantActionClassifierService).not_to receive(:new)

          described_class.perform_now(conversation, assistant)

          expect(conversation.messages.outgoing.count).to eq(0)
          expect(account.reload.usage_limits[:captain][:responses][:consumed]).to eq(0)
        end
      end

      it 'does not send a response when the conversation is no longer pending' do
        conversation.open!

        expect(mock_llm_chat_service).not_to receive(:generate_response)
        expect do
          described_class.perform_now(conversation, assistant)
        end.not_to(change { conversation.messages.outgoing.count })
      end
    end

    context 'when captain_v2 is enabled' do
      before do
        allow(account).to receive(:feature_enabled?).and_return(false)
        allow(account).to receive(:feature_enabled?).with('captain_integration_v2').and_return(true)
      end

      context 'with message burst protection' do
        it 'passes the responding message id to the runner' do
          expect(Captain::Assistant::AgentRunnerService).to receive(:new).with(
            assistant: assistant,
            conversation: conversation,
            run_options: Captain::Assistant::AgentRunnerService::RunOptions.new(
              responding_to_message_id: responding_to_message.id
            )
          )

          described_class.perform_now(conversation, assistant, responding_to_message.id)
        end

        it 'discards a response when the runner sees a newer customer message' do
          allow(mock_agent_runner_service).to receive(:generate_response) do
            create(:message, account: account, conversation: conversation, content: 'New context', message_type: :incoming)
            { 'response' => 'Stale response', 'handoff_tool_called' => false }
          end
          allow(mock_agent_runner_service).to receive(:response_discarded?).and_return(true)
          allow(Rails.configuration.dispatcher).to receive(:dispatch).and_call_original

          described_class.perform_now(conversation, assistant, responding_to_message.id)

          expect(Rails.configuration.dispatcher).to have_received(:dispatch).with(
            Events::Types::CONVERSATION_TYPING_OFF, kind_of(Time),
            conversation: conversation, user: assistant, is_private: false
          ).once
          expect(conversation.messages.outgoing.count).to eq(0)
          expect(account.reload.usage_limits[:captain][:responses][:consumed]).to eq(0)
        end

        it 'checks freshness itself after generation' do
          allow(mock_agent_runner_service).to receive(:generate_response) do
            create(:message, account: account, conversation: conversation, content: 'New context', message_type: :incoming)
            { 'response' => 'Stale response', 'handoff_tool_called' => false }
          end
          allow(mock_agent_runner_service).to receive(:response_discarded?).and_return(false)

          described_class.perform_now(conversation, assistant, responding_to_message.id)

          expect(conversation.messages.outgoing.count).to eq(0)
          expect(account.reload.usage_limits[:captain][:responses][:consumed]).to eq(0)
        end

        it 'does not emit a response completed event for a stale response' do
          allow(mock_agent_runner_service).to receive(:generate_response) do
            create(:message, account: account, conversation: conversation, content: 'New context', message_type: :incoming)
            { 'response' => 'Stale response', 'handoff_tool_called' => false }
          end

          expect(Captain::ConversationEvents).not_to receive(:response_completed)

          described_class.perform_now(conversation, assistant, responding_to_message.id)
        end

        it 'emits only the response failed event when generation raises after a newer message arrived' do
          allow(mock_agent_runner_service).to receive(:generate_response) do
            create(:message, account: account, conversation: conversation, content: 'New context', message_type: :incoming)
            raise StandardError, 'llm down'
          end

          expect(Captain::ConversationEvents).to receive(:response_failed)
            .with(conversation: conversation, assistant: assistant, reason: 'standard_error', at: kind_of(Time))
          expect(Captain::ConversationEvents).not_to receive(:handed_off)

          described_class.perform_now(conversation, assistant, responding_to_message.id)

          expect(conversation.messages.outgoing.count).to eq(0)
          expect(conversation.reload.status).to eq('pending')
        end

        it 'keeps the pending response fresh when an email auto reply arrives' do
          create(
            :message,
            conversation: conversation,
            message_type: :incoming,
            content_type: :incoming_email,
            content_attributes: { email: { auto_reply: true } }
          )

          described_class.perform_now(conversation, assistant, responding_to_message.id)

          expect(conversation.messages.outgoing.last.content).to eq('Hey, welcome to Captain V2')
          expect(account.reload.usage_limits[:captain][:responses][:consumed]).to eq(1)
        end
      end

      it 'passes message history with resolution markers to agent runner service' do
        same_second = Time.current.change(usec: 0)
        responding_to_message.update!(created_at: same_second, updated_at: same_second)
        create(
          :message,
          conversation: conversation,
          sender: assistant,
          content: 'Earlier answer [[1](https://help.example.com/private-from-model)]',
          message_type: :outgoing,
          additional_attributes: {
            Captain::Assistant::ResponseParts::MESSAGE_ATTRIBUTE_KEY => [
              { 'text' => 'Earlier answer', 'citation_indexes' => [1] }
            ]
          },
          created_at: same_second,
          updated_at: same_second
        )
        create(
          :message,
          conversation: conversation,
          message_type: :activity,
          content: 'Conversation was marked resolved by Alice',
          content_attributes: { activity: { type: 'conversation_status_changed', status: 'resolved' } },
          created_at: same_second,
          updated_at: same_second
        )
        create(:message, account: account, conversation: conversation, message_type: :activity, content: 'Assigned to agent',
                         created_at: same_second, updated_at: same_second)
        create(:message, account: account, conversation: conversation, content: 'Fresh question', message_type: :incoming, created_at: same_second,
                         updated_at: same_second)

        expected_messages = [
          { content: 'Hello', role: 'user' },
          { content: 'Earlier answer', role: 'assistant' },
          {
            content: Captain::Conversation::MessageHistoryBuilderService::RESOLUTION_MARKER,
            role: 'assistant'
          },
          { content: 'Fresh question', role: 'user' }
        ]

        expect(mock_agent_runner_service).to receive(:generate_response).with(
          message_history: expected_messages
        )

        described_class.perform_now(conversation, assistant)
      end

      it 'does not restore deleted Captain response parts into message history' do
        deleted_content = I18n.t('conversations.messages.deleted')
        create(
          :message,
          conversation: conversation,
          sender: assistant,
          content: deleted_content,
          content_attributes: { deleted: true },
          message_type: :outgoing,
          additional_attributes: {
            Captain::Assistant::ResponseParts::MESSAGE_ATTRIBUTE_KEY => [
              { 'text' => 'Sensitive deleted answer', 'citation_indexes' => [] }
            ]
          }
        )

        expect(mock_agent_runner_service).to receive(:generate_response).with(
          message_history: [
            { content: 'Hello', role: 'user' },
            { content: deleted_content, role: 'assistant' }
          ]
        )

        described_class.perform_now(conversation, assistant)
      end

      it 'generates and processes response' do
        described_class.perform_now(conversation, assistant)
        expect(conversation.messages.count).to eq(2)
        expect(conversation.messages.outgoing.count).to eq(1)
        expect(conversation.messages.last.content).to eq('Hey, welcome to Captain V2')
        expect(
          conversation.messages.last.additional_attributes[Captain::Assistant::ResponseParts::MESSAGE_ATTRIBUTE_KEY]
        ).to eq(v2_response_parts)
      end

      it 'increments usage response' do
        described_class.perform_now(conversation, assistant)
        account.reload
        expect(account.usage_limits[:captain][:responses][:consumed]).to eq(1)
      end

      context 'with structured citations' do
        before do
          allow(Resolv).to receive(:getaddresses).and_return(['93.184.216.34'])

          first_document = create(:captain_document, assistant: assistant, external_link: 'https://help.example.com/password')
          second_document = create(:captain_document, assistant: assistant, external_link: 'https://help.example.com/email')
          run_result = Agents::RunResult.new(
            output: { 'response_parts' => v2_response_parts, 'reasoning' => 'Used the FAQ results' },
            context: {
              state: {
                Captain::Assistant::CITATION_SOURCES_STATE_KEY => {
                  1 => first_document.id,
                  2 => second_document.id
                }
              }
            }
          )
          allow(mock_agent_runner_service).to receive(:last_run_result).and_return(run_result)
          assistant.update!(config: assistant.config.merge('feature_citation' => true))
        end

        it 'does not render links when citations are disabled' do
          assistant.update!(config: assistant.config.merge('feature_citation' => false))
          v2_response_parts.first['citation_indexes'] = [1]

          described_class.perform_now(conversation, assistant)

          expect(conversation.messages.outgoing.last.content).to eq('Hey, welcome to Captain V2')
        end

        it 'renders one cited document from the trusted run mapping' do
          v2_response_parts.first['citation_indexes'] = [1]

          described_class.perform_now(conversation, assistant)

          expect(conversation.messages.outgoing.last.content).to eq(
            'Hey, welcome to Captain V2 [[1](https://help.example.com/password)]'
          )
          cited_document_id = mock_agent_runner_service.last_run_result.context[:state][Captain::Assistant::CITATION_SOURCES_STATE_KEY][1]
          expect(Captain::AgentSession.last.cited_document_ids).to eq([cited_document_id])
        end

        it 'encodes Markdown delimiters in citation URLs' do
          document = create(
            :captain_document,
            assistant: assistant,
            external_link: 'https://help.example.com/guides/reset_(new)'
          )
          citation_sources = mock_agent_runner_service.last_run_result.context[:state][Captain::Assistant::CITATION_SOURCES_STATE_KEY]
          citation_sources[3] = document.id
          v2_response_parts.first['citation_indexes'] = [3]

          described_class.perform_now(conversation, assistant)

          content = conversation.messages.outgoing.last.content
          expect(content).to eq('Hey, welcome to Captain V2 [[1](https://help.example.com/guides/reset_%28new%29)]')
          expect(ChatwootMarkdownRenderer.new(content).render_message.to_s).to include(
            '<a href="https://help.example.com/guides/reset_%28new%29">1</a>'
          )
        end

        it 'renders a citation after a closing code fence' do
          v2_response_parts.replace(
            [
              { 'text' => "```ruby\nputs 'hello'\n```", 'citation_indexes' => [1] },
              { 'text' => 'Continue with the next step.', 'citation_indexes' => [2] }
            ]
          )

          described_class.perform_now(conversation, assistant)

          content = conversation.messages.outgoing.last.content
          expect(content).to eq(
            "```ruby\nputs 'hello'\n```\n[[1](https://help.example.com/password)]\n\n" \
            'Continue with the next step. [[2](https://help.example.com/email)]'
          )

          rendered_content = ChatwootMarkdownRenderer.new(content).render_message.to_s
          expect(rendered_content).to include("</code></pre>\n<p>[<a href=\"https://help.example.com/password\">1</a>]</p>")
          expect(rendered_content).to include('<p>Continue with the next step.')
        end

        it 'preserves response part order and numbers trusted sources by first appearance' do
          v2_response_parts.replace(
            [
              { 'text' => 'Email changes are in settings.', 'citation_indexes' => [2] },
              { 'text' => 'Password resets use the reset link.', 'citation_indexes' => [1] }
            ]
          )

          described_class.perform_now(conversation, assistant)

          expect(conversation.messages.outgoing.last.content).to eq(
            "Email changes are in settings. [[1](https://help.example.com/email)]\n\n" \
            'Password resets use the reset link. [[2](https://help.example.com/password)]'
          )
        end

        it 'reuses a display number when a response cites the same source more than once' do
          v2_response_parts.replace(
            [
              { 'text' => 'Use the reset link.', 'citation_indexes' => [1, 1] },
              { 'text' => 'The same page has the next steps.', 'citation_indexes' => [1] }
            ]
          )

          described_class.perform_now(conversation, assistant)

          expect(conversation.messages.outgoing.last.content).to eq(
            "Use the reset link. [[1](https://help.example.com/password)]\n\n" \
            'The same page has the next steps. [[1](https://help.example.com/password)]'
          )
        end

        it 'ignores unknown indexes and non-numeric citation values' do
          v2_response_parts.first['citation_indexes'] = [99, 'https://model.example/source']

          described_class.perform_now(conversation, assistant)

          expect(conversation.messages.outgoing.last.content).to eq('Hey, welcome to Captain V2')
        end

        it 'renders a wrong but valid index only through its trusted source mapping' do
          v2_response_parts.first['citation_indexes'] = [2, 'https://model.example/source']

          described_class.perform_now(conversation, assistant)

          content = conversation.messages.outgoing.last.content
          expect(content).to eq('Hey, welcome to Captain V2 [[1](https://help.example.com/email)]')
          expect(content).not_to include('model.example')
        end

        it 'does not render mapped PDF or non-public sources' do
          pdf_document = create(
            :captain_document,
            assistant: assistant,
            external_link: 'https://storage.example.com/private-file.pdf?token=secret'
          )
          citation_sources = mock_agent_runner_service.last_run_result.context[:state][Captain::Assistant::CITATION_SOURCES_STATE_KEY]
          citation_sources[3] = pdf_document.id
          citation_sources[4] = 0
          v2_response_parts.first['citation_indexes'] = [3, 4]

          described_class.perform_now(conversation, assistant)

          expect(conversation.messages.outgoing.last.content).to eq('Hey, welcome to Captain V2')
        end

        it 'joins valid markdown parts and drops blank or invalid parts' do
          v2_response_parts.replace(
            [
              { 'text' => "  **Steps**\n\n- Open settings  ", 'citation_indexes' => [] },
              { 'text' => '   ', 'citation_indexes' => [1] },
              'invalid',
              { 'text' => 'Save the change.', 'citation_indexes' => ['1'] }
            ]
          )

          described_class.perform_now(conversation, assistant)

          message = conversation.messages.outgoing.last
          expect(message.content).to eq("**Steps**\n\n- Open settings\n\nSave the change.")
          expect(message.additional_attributes[Captain::Assistant::ResponseParts::MESSAGE_ATTRIBUTE_KEY]).to eq(
            [
              { 'text' => "**Steps**\n\n- Open settings", 'citation_indexes' => [] },
              { 'text' => 'Save the change.', 'citation_indexes' => [] }
            ]
          )
        end
      end

      it 'emits a response completed event' do
        expect(Captain::ConversationEvents).to receive(:response_completed)
          .with(conversation: conversation, assistant: assistant, message: kind_of(Message), at: kind_of(Time))

        described_class.perform_now(conversation, assistant)
      end

      it 'emits response failed and generation failure handoff events when the runner returns an error response' do
        allow(mock_agent_runner_service).to receive(:generate_response).and_return(
          { 'response' => 'conversation_handoff', 'reasoning' => 'Error occurred: llm down', 'error' => true,
            'error_reason' => 'standard_error', 'handoff_tool_called' => false }
        )

        expect(Captain::ConversationEvents).to receive(:response_failed)
          .with(conversation: conversation, assistant: assistant, reason: 'standard_error', at: kind_of(Time))
        expect(Captain::ConversationEvents).to receive(:handed_off)
          .with(conversation: conversation, assistant: assistant, source: 'generation_failure', reason_category: :tool_failure, at: kind_of(Time))

        described_class.perform_now(conversation, assistant)
      end

      it 'emits response failed and generation failure handoff events when generation raises' do
        allow(mock_agent_runner_service).to receive(:generate_response).and_raise(StandardError, 'llm down')

        expect(Captain::ConversationEvents).to receive(:response_failed)
          .with(conversation: conversation, assistant: assistant, reason: 'standard_error', at: kind_of(Time))
        expect(Captain::ConversationEvents).to receive(:handed_off)
          .with(conversation: conversation, assistant: assistant, source: 'generation_failure', reason_category: :tool_failure, at: kind_of(Time))

        described_class.perform_now(conversation, assistant)
      end
    end

    context 'when captain_v2 handoff tool fires during agent execution' do
      before do
        allow(account).to receive(:feature_enabled?).and_return(false)
        allow(account).to receive(:feature_enabled?).with('captain_integration_v2').and_return(true)
        allow(mock_agent_runner_service).to receive(:handoff_completed?).and_return(true)
      end

      it 'creates a public handoff message after the generated response is discarded' do
        allow(mock_agent_runner_service).to receive(:response_discarded?).and_return(true)
        allow(mock_agent_runner_service).to receive(:generate_response) do
          conversation.update!(status: :open)
          { 'response' => 'Let me connect you', 'handoff_tool_called' => true }
        end

        described_class.perform_now(conversation, assistant)

        public_messages = conversation.messages.outgoing.where(private: false)
        expect(public_messages.count).to eq(1)
        expect(public_messages.last.content).to eq(I18n.t('conversations.captain.handoff'))
      end

      it 'does not call bot_handoff! again when conversation is already open' do
        allow(mock_agent_runner_service).to receive(:generate_response) do
          conversation.update!(status: :open)
          { 'response' => 'Let me connect you', 'handoff_tool_called' => true }
        end

        expect(conversation).not_to receive(:bot_handoff!)

        described_class.perform_now(conversation, assistant)
      end

      it 'does not create a duplicate out of office message' do
        allow(mock_agent_runner_service).to receive(:generate_response) do
          conversation.update!(status: :open)
          { 'response' => 'Let me connect you', 'handoff_tool_called' => true }
        end

        described_class.perform_now(conversation, assistant)

        expect(conversation.messages.template.count).to eq(0)
      end

      it 'preserves waiting_since when HandoffTool already called bot_handoff!' do
        original_waiting_since = 5.minutes.ago
        conversation.update!(waiting_since: original_waiting_since)

        allow(mock_agent_runner_service).to receive(:generate_response) do
          conversation.update!(status: :open, waiting_since: original_waiting_since)
          { 'response' => 'Let me connect you', 'handoff_tool_called' => true }
        end

        described_class.perform_now(conversation, assistant)

        expect(conversation.reload.waiting_since).to be_within(1.second).of(original_waiting_since)
      end

      it 'does not hand off when handoff_tool_called is false' do
        allow(mock_agent_runner_service).to receive(:handoff_completed?).and_return(false)
        allow(mock_agent_runner_service).to receive(:generate_response).and_return({
                                                                                     'response' => 'Hi! How can I help you?',
                                                                                     'handoff_tool_called' => false
                                                                                   })

        described_class.perform_now(conversation, assistant)

        expect(conversation.messages.outgoing.count).to eq(1)
        expect(conversation.messages.last.content).to eq('Hi! How can I help you?')
        expect(conversation.reload.status).to eq('pending')
      end

      it 'falls back to a full V1 handoff when HandoffTool fired but failed to commit' do
        allow(mock_agent_runner_service).to receive(:handoff_completed?).and_return(false)
        allow(mock_agent_runner_service).to receive(:generate_response).and_return({
                                                                                     'response' => 'I tried to hand off',
                                                                                     'handoff_tool_called' => true
                                                                                   })
        expect(Captain::ConversationEvents).to receive(:handed_off)
          .with(conversation: conversation, assistant: assistant, source: 'tool', reason_category: :tool_failure, at: kind_of(Time))

        described_class.perform_now(conversation, assistant)

        conversation.reload
        expect(conversation.status).to eq('open')
        public_messages = conversation.messages.outgoing.where(private: false)
        expect(public_messages.count).to eq(1)
        expect(public_messages.last.content).to eq(I18n.t('conversations.captain.handoff'))
      end
    end

    context 'when capturing assistant sessions' do
      let(:run_context) do
        captured_document = create(:captain_document, account: account, assistant: assistant)
        captured_faq = create(:captain_assistant_response, account: account, assistant: assistant, documentable: captured_document)
        {
          session_id: "#{account.id}_#{conversation.display_id}",
          current_agent: 'Assistant',
          turn_count: 1,
          conversation_history: [
            { role: :assistant, tool_calls: [{ name: 'previous_turn_tool', arguments: { secret: 'not stored' } }] },
            { role: :user, content: 'Hello' },
            { role: :assistant, content: 'Hey, welcome to Captain V2', agent_name: 'Assistant',
              tool_calls: [{ name: 'faq_lookup', arguments: { secret: 'not stored' } }] }
          ],
          state: { cw_metadata: { faq_ids: [captured_faq.id], document_ids: [captured_document.id] } }
        }
      end
      let(:usage) do
        Agents::RunContext::Usage.new.tap do |u|
          u.input_tokens = 100
          u.output_tokens = 20
          u.total_tokens = 120
        end
      end
      let(:run_result) { Agents::RunResult.new(output: { 'response' => 'Hey, welcome to Captain V2' }, usage: usage, context: run_context) }

      before do
        allow(account).to receive(:feature_enabled?).and_return(false)
        allow(account).to receive(:feature_enabled?).with('captain_integration_v2').and_return(true)
        allow(mock_agent_runner_service).to receive(:last_run_result).and_return(run_result)
      end

      it 'creates a session for a delivered response' do
        described_class.perform_now(conversation, assistant)

        session = Captain::AgentSession.last
        expect(session).to have_attributes(
          account_id: account.id,
          assistant_id: assistant.id,
          subject_id: conversation.id,
          subject_type: 'Conversation',
          result_id: conversation.messages.outgoing.last.id,
          result_type: 'Message',
          llm_model: 'openai-gpt-6-luna',
          credits_consumed: 1.0,
          faq_ids: run_context.dig(:state, :cw_metadata, :faq_ids),
          cited_document_ids: [],
          document_ids: run_context.dig(:state, :cw_metadata, :document_ids),
          scenario_ids: [],
          user_id: nil
        )
        expect(conversation.captain_decisions.sole).to have_attributes(
          agent_session_id: session.id, anchor_message_id: session.result_id,
          evidence: include('document_ids' => run_context.dig(:state, :cw_metadata, :document_ids), 'tools' => ['faq_lookup'])
        )
        expect(session).to be_session_assistant
        expect(session.run_context.first).to include('role' => 'user', 'content' => 'Hello')
      end

      it 'creates a zero-credit session when the handoff tool fired' do
        allow(mock_agent_runner_service).to receive(:handoff_completed?).and_return(true)
        allow(mock_agent_runner_service).to receive(:generate_response) do
          conversation.update!(status: :open)
          { 'response' => 'Let me connect you', 'handoff_tool_called' => true }
        end

        described_class.perform_now(conversation, assistant)

        session = Captain::AgentSession.last
        expect(session.credits_consumed).to eq(0.0)
        expect(session.result_id).to eq(conversation.messages.outgoing.where(private: false).last.id)
        expect(account.reload.usage_limits[:captain][:responses][:consumed]).to eq(0)
      end

      it 'attributes the handoff session to the private reason note when the tool recorded one' do
        allow(mock_agent_runner_service).to receive(:handoff_completed?).and_return(true)
        handoff_note = create(:message, conversation: conversation, account: account, message_type: :outgoing,
                                        private: true, sender: assistant, content: 'Needs a human')
        run_context[:state][:cw_metadata][:handoff_note_id] = handoff_note.id
        allow(mock_agent_runner_service).to receive(:generate_response) do
          conversation.update!(status: :open)
          { 'response' => 'Let me connect you', 'handoff_tool_called' => true }
        end

        described_class.perform_now(conversation, assistant)

        session = Captain::AgentSession.last
        expect(session.credits_consumed).to eq(0.0)
        expect(session.result_id).to eq(handoff_note.id)
      end

      it 'creates a zero-credit session when the handoff tool fired but failed to commit' do
        allow(mock_agent_runner_service).to receive(:generate_response).and_return({
                                                                                     'response' => 'I tried to hand off',
                                                                                     'handoff_tool_called' => true
                                                                                   })

        described_class.perform_now(conversation, assistant)

        session = Captain::AgentSession.last
        expect(session.credits_consumed).to eq(0.0)
        expect(session.result_id).to eq(conversation.messages.outgoing.where(private: false).last.id)
      end

      it 'still delivers the reply when session capture fails' do
        allow(Captain::AgentSession).to receive(:create!).and_raise(StandardError, 'capture failed')
        allow(ChatwootExceptionTracker).to receive(:new).and_call_original

        expect do
          described_class.perform_now(conversation, assistant)
        end.not_to raise_error

        expect(conversation.messages.outgoing.count).to eq(1)
        expect(conversation.messages.outgoing.last.content).to eq('Hey, welcome to Captain V2')
        expect(conversation.reload.status).to eq('pending')
        expect(conversation.captain_decisions.sole).to have_attributes(agent_session_id: nil, kind: 'reply')
        expect(ChatwootExceptionTracker).to have_received(:new)
      end
    end

    # Regression (PR #13417): wrapping create_handoff_message and bot_handoff! in the
    # same transaction defers the message's after_create_commit until commit, at which
    # point it clears waiting_since (bot_response). The handoff path must stay outside
    # the transaction so the callback fires before bot_handoff! sets waiting_since.
    context 'when handoff is requested' do
      let(:conversation) { create(:conversation, inbox: inbox, account: account, status: :pending) }
      let(:agent) { create(:user, account: account, role: :agent) }

      before do
        allow(account).to receive(:feature_enabled?).and_return(false)
        allow(account).to receive(:feature_enabled?).with('captain_integration_v2').and_return(false)
        allow(mock_llm_chat_service).to receive(:generate_response).and_return({ 'response' => 'conversation_handoff' })
      end

      it 'sets waiting_since to approximately the handoff time' do
        # Don't use freeze_time here: we need a real gap between the seeded waiting_since
        # and Time.current, otherwise "preserved" and "reset" both look identical.
        conversation.update!(waiting_since: 10.minutes.ago)

        described_class.perform_now(conversation, assistant)

        conversation.reload
        expect(conversation.status).to eq('open')
        expect(conversation.waiting_since).to be_within(5.seconds).of(Time.current)
      end

      it 'preserves waiting_since so a human reply consumes it for reply_time tracking' do
        described_class.perform_now(conversation, assistant)

        conversation.reload
        expect(conversation.waiting_since).to be_present

        # A human reply clears waiting_since (consumed by dispatch_create_events
        # to emit FIRST_REPLY_CREATED or REPLY_CREATED for reply_time tracking).
        create(:message, account: account, conversation: conversation, message_type: :outgoing,
                         sender: agent, inbox: inbox)
        expect(conversation.reload.waiting_since).to be_nil
      end
    end

    context 'when message contains an image' do
      let(:message_with_image) do
        create(:message, account: account, conversation: conversation, message_type: :incoming, content: 'Can you help with this error?')
      end
      let(:image_attachment) do
        message_with_image.attachments.create!(account: account, file_type: :image, external_url: 'https://example.com/error.jpg')
      end

      before do
        image_attachment
      end

      it 'includes image URL directly in the message content for OpenAI vision analysis' do
        # Expect the generate_response to receive multimodal content with image URL
        expect(mock_llm_chat_service).to receive(:generate_response) do |**kwargs|
          history = kwargs[:message_history]
          last_entry = history.last
          expect(last_entry[:content]).to be_an(Array)
          expect(last_entry[:content].any? { |part| part[:type] == 'text' && part[:text] == 'Can you help with this error?' }).to be true
          expect(last_entry[:content].any? do |part|
            part[:type] == 'image_url' && part[:image_url][:url] == 'https://example.com/error.jpg'
          end).to be true
          { 'response' => 'I can see the error in your image. It appears to be a database connection issue.' }
        end

        described_class.perform_now(conversation, assistant)
      end
    end
  end

  describe 'image processing failures' do
    let(:conversation) { create(:conversation, inbox: inbox, account: account, status: :pending) }
    let(:mock_llm_chat_service) { instance_double(Captain::Llm::AssistantChatService) }
    let(:mock_message_builder) { instance_double(Captain::OpenAiMessageBuilderService) }

    before do
      create(:message, account: account, conversation: conversation, content: 'Hello with image', message_type: :incoming)
      allow(Captain::Llm::AssistantChatService).to receive(:new).and_return(mock_llm_chat_service)
      allow(Captain::OpenAiMessageBuilderService).to receive(:new).with(message: anything).and_return(mock_message_builder)
      allow(mock_message_builder).to receive(:generate_content).and_return('Hello with image')
      allow(mock_llm_chat_service).to receive(:generate_response).and_return({ 'response' => 'Test response' })
    end

    context 'when ActiveStorage::FileNotFoundError occurs' do
      it 'handles file errors and triggers handoff' do
        allow(mock_message_builder).to receive(:generate_content)
          .and_raise(ActiveStorage::FileNotFoundError, 'Image file not found')

        expect do
          described_class.perform_now(conversation, assistant)
        end.not_to have_enqueued_job(described_class)

        expect(conversation.reload.status).to eq('open')
      end

      it 'succeeds when no error occurs' do
        # Don't raise any error, should succeed normally
        allow(mock_message_builder).to receive(:generate_content)
          .and_return('Image content processed successfully')

        described_class.perform_now(conversation, assistant)

        expect(conversation.messages.outgoing.count).to eq(1)
        expect(conversation.messages.outgoing.last.content).to eq('Test response')
      end
    end

    context 'when Faraday::BadRequestError occurs' do
      it 'handles API errors and triggers handoff' do
        allow(mock_llm_chat_service).to receive(:generate_response)
          .and_raise(Faraday::BadRequestError, 'Bad request to image service')
        allow(Rails.logger).to receive(:info).and_call_original

        expect do
          described_class.perform_now(conversation, assistant)
        end.not_to have_enqueued_job(described_class)
        expect(conversation.reload.status).to eq('open')
        expect(Rails.logger).to have_received(:info).with(include('source=error reason=faraday_bad_request_error'))
      end

      it 'succeeds when no error occurs' do
        # Don't raise any error, should succeed normally
        allow(mock_llm_chat_service).to receive(:generate_response)
          .and_return({ 'response' => 'Response after retry' })

        described_class.perform_now(conversation, assistant)

        expect(conversation.messages.outgoing.last.content).to eq('Response after retry')
      end
    end

    context 'when image processing fails permanently' do
      before do
        allow(mock_message_builder).to receive(:generate_content)
          .and_raise(ActiveStorage::FileNotFoundError, 'Image permanently unavailable')
      end

      it 'triggers handoff immediately without retrying or re-raising' do
        expect(ChatwootExceptionTracker).to receive(:new).and_call_original

        expect do
          described_class.perform_now(conversation, assistant)
        end.not_to have_enqueued_job(described_class)

        expect(conversation.reload.status).to eq('open')
      end
    end

    context 'when non-retryable error occurs' do
      let(:standard_error) { StandardError.new('Generic error') }

      before do
        allow(mock_llm_chat_service).to receive(:generate_response).and_raise(standard_error)
      end

      it 'handles error and triggers handoff' do
        expect(ChatwootExceptionTracker).to receive(:new)
          .with(standard_error, account: account)
          .and_call_original

        described_class.perform_now(conversation, assistant)

        expect(conversation.reload.status).to eq('open')
      end

      it 'ensures Current.executed_by is reset' do
        expect(Current).to receive(:executed_by=).with(assistant)
        expect(Current).to receive(:executed_by=).with(nil)

        described_class.perform_now(conversation, assistant)
      end
    end
  end

  describe 'job configuration' do
    it 'limits generation to three attempts with waits of five and twenty seconds' do
      expect(described_class::MAX_GENERATION_ATTEMPTS).to eq(3)
      expect(described_class::GENERATION_RETRY_WAITS).to eq([5.seconds, 20.seconds])
    end

    it 'defines MAX_MESSAGE_LENGTH constant' do
      expect(described_class::MAX_MESSAGE_LENGTH).to eq(10_000)
    end
  end

  describe 'out of office message after handoff' do
    let(:conversation) { create(:conversation, inbox: inbox, account: account, status: :pending) }
    let(:mock_llm_chat_service) { instance_double(Captain::Llm::AssistantChatService) }

    before do
      create(:message, account: account, conversation: conversation, content: 'Hello', message_type: :incoming)
      allow(Captain::Llm::AssistantChatService).to receive(:new).and_return(mock_llm_chat_service)
      allow(account).to receive(:feature_enabled?).and_return(false)
      allow(account).to receive(:feature_enabled?).with('captain_integration_v2').and_return(false)
    end

    context 'when handoff occurs outside business hours' do
      before do
        inbox.update!(
          working_hours_enabled: true,
          out_of_office_message: 'We are currently closed. Please leave your email.'
        )
        inbox.working_hours.find_by(day_of_week: Time.current.in_time_zone(inbox.timezone).wday).update!(
          closed_all_day: true,
          open_all_day: false
        )
        allow(mock_llm_chat_service).to receive(:generate_response).and_return({ 'response' => 'conversation_handoff' })
      end

      it 'sends only the out-of-office message on an out-of-hours handoff' do
        expect do
          described_class.perform_now(conversation, assistant)
        end.to change { conversation.messages.template.count }.by(1)

        expect(conversation.reload.status).to eq('open')
        ooo_message = conversation.messages.template.last
        expect(ooo_message.content).to eq('We are currently closed. Please leave your email.')
        expect(conversation.messages.where(private: false).where.not(message_type: :incoming).count).to eq(1)
        expect(conversation.messages.where(private: true).sole.content_attributes['captain_handoff']['source']).to eq('tool')
      end
    end

    context 'when handoff occurs within business hours' do
      before do
        inbox.update!(
          working_hours_enabled: true,
          out_of_office_message: 'We are currently closed.'
        )
        inbox.working_hours.find_by(day_of_week: Time.current.in_time_zone(inbox.timezone).wday).update!(
          open_all_day: true,
          closed_all_day: false
        )
        allow(mock_llm_chat_service).to receive(:generate_response).and_return({ 'response' => 'conversation_handoff' })
      end

      it 'does not send out of office message after handoff' do
        expect do
          described_class.perform_now(conversation, assistant)
        end.not_to(change { conversation.messages.template.count })

        expect(conversation.reload.status).to eq('open')
      end
    end

    context 'when handoff occurs due to error outside business hours' do
      before do
        inbox.update!(
          working_hours_enabled: true,
          out_of_office_message: 'We are currently closed.'
        )
        inbox.working_hours.find_by(day_of_week: Time.current.in_time_zone(inbox.timezone).wday).update!(
          closed_all_day: true,
          open_all_day: false
        )
        allow(mock_llm_chat_service).to receive(:generate_response).and_raise(StandardError, 'API error')
      end

      it 'leaves a handoff note on generation failure' do
        described_class.perform_now(conversation, assistant)

        expect(conversation.messages.where(private: true).sole).to have_attributes(
          content: I18n.t('captain.notes.handoff_generation_failure', assistant: assistant.name),
          content_attributes: { 'captain_handoff' => { 'reason_category' => 'tool_failure', 'source' => 'generation_failure' } }
        )
        expect(conversation.messages.where(private: false).where.not(message_type: :incoming).count).to eq(1)
      end

      it 'sends out of office message after error-triggered handoff' do
        expect do
          described_class.perform_now(conversation, assistant)
        end.to change { conversation.messages.template.count }.by(1)

        expect(conversation.reload.status).to eq('open')
        ooo_message = conversation.messages.template.last
        expect(ooo_message.content).to eq('We are currently closed.')
      end
    end

    context 'when no out of office message is configured' do
      before do
        inbox.update!(
          working_hours_enabled: true,
          out_of_office_message: nil
        )
        inbox.working_hours.find_by(day_of_week: Time.current.in_time_zone(inbox.timezone).wday).update!(
          closed_all_day: true,
          open_all_day: false
        )
        allow(mock_llm_chat_service).to receive(:generate_response).and_return({ 'response' => 'conversation_handoff' })
      end

      it 'does not send out of office message' do
        expect do
          described_class.perform_now(conversation, assistant)
        end.not_to(change { conversation.messages.template.count })
      end
    end
  end

  describe 'the reply limit' do
    let(:conversation) { create(:conversation, inbox: inbox, account: account, status: :open) }

    before do
      assistant.update!(config: assistant.config.merge('max_replies_per_conversation' => 2))
      conversation.update!(status: :pending, ai_assignee: assistant)
      2.times { create(:message, account: account, conversation: conversation, message_type: :outgoing, sender: assistant, content: 'respuesta') }
      create(:message, account: account, conversation: conversation, content: 'otra pregunta', message_type: :incoming)
      allow(Captain::Llm::AssistantChatService).to receive(:new).and_raise('Captain must not generate past its limit')
      allow(Captain::Assistant::AgentRunnerService).to receive(:new).and_raise('Captain must not generate past its limit')
    end

    it 'sends only the out-of-office message on reply limit outside hours' do
      inbox.update!(working_hours_enabled: true, out_of_office_message: 'We are closed.')
      inbox.working_hours.each { |hours| hours.update!(closed_all_day: true, open_all_day: false) }

      described_class.perform_now(conversation, assistant)

      expect(conversation.messages.where(private: false).where.not(content: 'respuesta').where.not(message_type: :incoming).pluck(:content))
        .to eq(['We are closed.'])
      expect(conversation.messages.where(private: true).count).to eq(1)
    end

    it 'leaves a handoff note on reply limit' do
      described_class.perform_now(conversation, assistant)

      expect(conversation.messages.where(private: true).sole).to have_attributes(
        content: I18n.t('captain.notes.handoff_reply_limit', assistant: assistant.name),
        content_attributes: { 'captain_handoff' => { 'reason_category' => 'policy_restriction', 'source' => 'reply_limit' } }
      )
    end

    it 'says goodbye with the handoff message once and leaves the conversation to the team' do
      allow(Rails.configuration.dispatcher).to receive(:dispatch).and_call_original

      expect { described_class.perform_now(conversation, assistant) }.to change { conversation.messages.outgoing.where(private: false).count }.by(1)
      expect(Rails.configuration.dispatcher).to have_received(:dispatch).with(
        Events::Types::CONVERSATION_TYPING_ON, kind_of(Time),
        conversation: conversation, user: assistant, is_private: false
      ).once
      expect(Rails.configuration.dispatcher).to have_received(:dispatch).with(
        Events::Types::CONVERSATION_TYPING_OFF, kind_of(Time),
        conversation: conversation, user: assistant, is_private: false
      ).once

      expect(conversation.messages.outgoing.where(private: false).last.content).to eq(I18n.t('conversations.captain.handoff'))
      expect(conversation.reload).to have_attributes(status: 'open', captain_state: 'escalated')
    end
  end
end
