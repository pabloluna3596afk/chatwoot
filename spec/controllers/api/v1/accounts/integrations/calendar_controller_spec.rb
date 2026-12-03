require 'rails_helper'

RSpec.describe 'Calendar Integration API', type: :request do
  let(:account) { create(:account) }
  let(:admin) { create(:user, account: account, role: :administrator) }
  let(:agent) { create(:user, account: account, role: :agent) }
  let(:agent_bot) { create(:agent_bot, account: account) }
  let(:contact) { create(:contact, account: account) }
  let(:connection) do
    CalendarConnection.create!(
      account: account, provider: 'google', email: 'agenda@example.com', refresh_token: 'refresh',
      access_token: 'access', access_token_expires_at: 1.hour.from_now, connected_by: admin, display_name: 'Agenda'
    )
  end
  let(:client) { instance_double(Integrations::GoogleCalendar::Client) }
  let(:base_url) { "/api/v1/accounts/#{account.id}/integrations/calendar_connections" }
  let(:bot_headers) { { api_access_token: agent_bot.access_token.token } }
  let(:slot_start) { '2030-01-15T10:00:00-05:00' }
  let(:slot_end) { '2030-01-15T10:30:00-05:00' }

  def event_params(overrides = {})
    { connection_id: connection.id, calendar_id: 'cal-1', summary: 'Consulta', start: slot_start, end: slot_end,
      contact_id: contact.id }.merge(overrides)
  end

  def local_event(attrs = {})
    connection.calendar_events.create!(
      {
        account: account, external_calendar_id: 'cal-1', google_event_id: "local-#{SecureRandom.hex(4)}",
        summary: 'Existing', start_at: Time.zone.parse(slot_start), end_at: Time.zone.parse(slot_end)
      }.merge(attrs)
    )
  end

  def event_lock_key(event_id)
    format(Redis::RedisKeys::CALENDAR_EVENT_LOCK, account_id: account.id, event_id: event_id)
  end

  before do
    connection.connection_calendars.create!(account: account, external_id: 'cal-1', summary: 'Main', is_enabled: true)
    allow(Integrations::GoogleCalendar::Client).to receive(:new).and_return(client)
    allow(client).to receive(:list_events).and_return([])
    allow(client).to receive(:create_event) do |**kwargs|
      { 'id' => "g-#{SecureRandom.hex(4)}", 'etag' => '"etag-1"', 'summary' => kwargs[:summary],
        'start' => { 'dateTime' => kwargs[:start_at].iso8601 }, 'end' => { 'dateTime' => kwargs[:end_at].iso8601 } }
    end
    allow(client).to receive(:update_event) do |**kwargs|
      { 'id' => kwargs[:event_id], 'etag' => '"etag-2"', 'summary' => kwargs[:summary],
        'start' => { 'dateTime' => kwargs[:start_at].iso8601 }, 'end' => { 'dateTime' => kwargs[:end_at].iso8601 } }
    end
    allow(client).to receive(:delete_event).and_return({})
    allow(client).to receive(:get_event) do |event_id:, **|
      record = connection.calendar_events.find_by!(google_event_id: event_id)
      { 'id' => event_id, 'etag' => record.etag, 'summary' => record.summary,
        'start' => { 'dateTime' => record.start_at.iso8601 }, 'end' => { 'dateTime' => record.end_at.iso8601 } }
    end
  end

  after { Redis::Alfred.delete(event_lock_key('stale-1')) }

  describe 'confirmation template preview' do
    let(:channel) do
      create(:channel_whatsapp, account: account, provider: 'whatsapp_cloud', sync_templates: false,
                                validate_provider_config: false, message_templates: [])
    end
    let(:conversation) { create(:conversation, account: account, inbox: channel.inbox) }

    it 'previews the latest conversation by contact without writing' do
      conversation
      expect do
        get "#{base_url}/confirmation_template", params: { contact_id: conversation.contact_id }, headers: admin.create_new_auth_token
      end.not_to change(Conversation, :count)
      expect(response).to have_http_status(:ok)
      expect(response.parsed_body).to include('new_conversation' => false, 'mode' => 'template')
    end

    it 'previews a new WhatsApp conversation without persisting it' do
      channel
      contact.update!(phone_number: '+593990000099')
      expect do
        get "#{base_url}/confirmation_template", params: { contact_id: contact.id }, headers: admin.create_new_auth_token
      end.not_to change(Conversation, :count)
      expect(response).to have_http_status(:ok)
      expect(response.parsed_body).to include('new_conversation' => true, 'mode' => 'template')
    end

    it 'returns no template while approval is pending and sends no message' do
      expect do
        get "#{base_url}/confirmation_template", params: { conversation_id: conversation.display_id }, headers: admin.create_new_auth_token
      end.not_to change(Message, :count)

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body).to include('template' => nil, 'mode' => 'template', 'available' => false,
                                              'unavailable_reason' => 'window_closed_without_template')
      expect(response.parsed_body['preview_source']).to eq('canonical')
      preview = response.parsed_body.fetch('preview_template')
      definition = Calendar::TemplateDefinitions.definition(:confirmation, Calendar::TemplateDefinitions.language(account))
      expect(preview.fetch('components').find { |item| item['type'] == 'BODY' }.fetch('text')).to eq(definition.fetch(:body))
      expect(preview.fetch('components').find { |item| item['type'] == 'BUTTONS' }.fetch('buttons').pluck('text')).to eq(definition.fetch(:buttons))
      expect(preview).not_to have_key('status')
    end

    it 'previews canonical delivery content without a number or inbox while keeping sending blocked and writing nothing' do
      contact.update!(phone_number: nil)
      expect do
        get "#{base_url}/confirmation_template", params: { contact_id: contact.id }, headers: admin.create_new_auth_token
      end.not_to(change { [Conversation.count, ContactInbox.count, Message.count] })

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body).to include('template' => nil, 'available' => false, 'unavailable_reason' => 'no_whatsapp_inbox',
                                              'preview_source' => 'canonical')
      expect(response.parsed_body.dig('preview_template', 'components').first.fetch('text')).to include('{{nombre}}', '{{cita}}')
    end

    it 'explains when the selected conversation is not WhatsApp Cloud' do
      other_conversation = create(:conversation, account: account)
      get "#{base_url}/confirmation_template", params: { conversation_id: other_conversation.display_id },
                                               headers: admin.create_new_auth_token

      expect(response.parsed_body).to include('available' => false, 'unavailable_reason' => 'not_whatsapp_cloud')
      expect(response.parsed_body.fetch('preview_template').fetch('components')).not_to be_empty
    end

    it 'explains a missing destination number even inside the messaging window' do
      conversation.contact_inbox.update_column(:source_id, '') # rubocop:disable Rails/SkipsModelValidations -- legacy fixture
      create(:message, account: account, conversation: conversation, message_type: :incoming)
      get "#{base_url}/confirmation_template", params: { conversation_id: conversation.display_id }, headers: admin.create_new_auth_token

      expect(response.parsed_body).to include('available' => false, 'unavailable_reason' => 'missing_number')
      expect(response.parsed_body.fetch('preview_template').fetch('components')).not_to be_empty
    end

    it 'explains that rescheduling requires an open window' do
      get "#{base_url}/confirmation_template", params: { conversation_id: conversation.display_id, reason: 'reschedule' },
                                               headers: admin.create_new_auth_token

      expect(response.parsed_body).to include('available' => false, 'unavailable_reason' => 'reschedule_window_closed')
    end

    it 'explains an invalid linked template without suggesting that the window is closed' do
      create(:message, account: account, conversation: conversation, message_type: :incoming)
      account.calendar_template_resources.create!(function: 'confirmation', language: Calendar::TemplateDefinitions.language(account),
                                                  waba_id: channel.provider_config['business_account_id'], template_name: 'cita_confirmacion',
                                                  status: 'incompatible')
      get "#{base_url}/confirmation_template", params: { conversation_id: conversation.display_id }, headers: admin.create_new_auth_token

      expect(response.parsed_body).to include('mode' => 'free', 'available' => false, 'unavailable_reason' => 'invalid_template')
    end

    it 'returns free rescheduling copy from the backend without sending or saving anything' do
      create(:message, account: account, conversation: conversation, message_type: :incoming)
      expect do
        get "#{base_url}/confirmation_template",
            params: { conversation_id: conversation.display_id, reason: 'reschedule' }, headers: admin.create_new_auth_token
      end.not_to change(Message, :count)
      expect(response).to have_http_status(:ok)
      expect(response.parsed_body).to include('mode' => 'free', 'available' => true, 'unavailable_reason' => nil)
      expect(response.parsed_body.dig('template', 'components').first['text']).to include('{{cita}}', '{{fecha}}', '{{hora}}')
    end

    it 'rejects undocumented notice reasons at the request boundary' do
      get "#{base_url}/confirmation_template",
          params: { conversation_id: conversation.display_id, reason: 'anything' }, headers: admin.create_new_auth_token
      expect(response).to have_http_status(:unprocessable_entity)
    end

    it 'denies another account and agents without access to the conversation' do
      get "#{base_url}/confirmation_template", params: { conversation_id: conversation.display_id }, headers: agent.create_new_auth_token
      expect(response).to have_http_status(:unauthorized)
      other_account = create(:account)
      get "/api/v1/accounts/#{other_account.id}/integrations/calendar_connections/confirmation_template",
          params: { conversation_id: conversation.display_id }, headers: admin.create_new_auth_token
      expect(response).to have_http_status(:unauthorized)
    end
  end

  malformed_switch_values = ['true', 1, {}, nil]
  %i[send_whatsapp_template send_google_invitation].each do |option|
    it "rejects malformed #{option} switches before writing or contacting Google" do
      malformed_switch_values.each do |value|
        post "#{base_url}/events", params: event_params(option => value), headers: admin.create_new_auth_token, as: :json
        expect(response).to have_http_status(:unprocessable_entity)
      end
      expect(client).not_to have_received(:create_event)
      expect(CalendarEvent.count).to eq(0)
    end
  end

  [true, false].each do |invite|
    it "creates the automatic human state with Google invitation #{invite}" do
      contact.update!(email: 'ana@example.com')

      post "#{base_url}/events", params: event_params(send_google_invitation: invite, send_whatsapp_template: false),
                                 headers: admin.create_new_auth_token, as: :json

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body.dig('payload', 'appointment_status')).to eq(invite ? 'pending_confirmation' : 'confirmed')
      expect(client).to have_received(:create_event).with(hash_including(attendee_email: invite ? contact.email : nil))
    end
  end

  it 'rejects a human Meet request without a Google invitation as invalid input' do
    post "#{base_url}/events", params: event_params(include_meet: true, send_google_invitation: false),
                               headers: admin.create_new_auth_token, as: :json

    expect(response).to have_http_status(:unprocessable_entity)
    expect(client).not_to have_received(:create_event)
    expect(CalendarEvent.count).to eq(0)
  end

  describe 'availability and status request validation' do
    let(:account) { create(:account, locale: 'es') }

    after do
      %w[invalid-status patch-cancel closed-day outside-hours].each { |id| Redis::Alfred.delete(event_lock_key(id)) }
    end

    outside_hours_ranges = [
      ['2030-01-15T07:30:00-05:00', '2030-01-15T08:00:00-05:00'],
      ['2030-01-15T19:45:00-05:00', '2030-01-15T20:15:00-05:00']
    ]
    cancelled_update_statuses = [nil, 'confirmed']
    boundary_ranges = [['08:00', '08:30'], ['19:30', '20:00']]

    [:agent, :bot].each do |actor|
      context "with #{actor} authentication" do
        let(:headers) { actor == :bot ? bot_headers : agent.create_new_auth_token }

        outside_hours_ranges.each do |start_at, end_at|
          it "rejects #{start_at} outside availability before Google" do
            post "#{base_url}/events", headers: headers, params: event_params(start: start_at, end: end_at), as: :json

            expect(response).to have_http_status(:unprocessable_entity)
            expect(response.parsed_body['error']).to eq(I18n.t('integration_apps.calendars.outside_hours', locale: :es))
            expect(client).not_to have_received(:create_event)
            expect(CalendarEvent.count).to eq(0)
            record = local_event(google_event_id: 'outside-hours')
            patch "#{base_url}/events/#{record.google_event_id}",
                  headers: headers, params: event_params(start: start_at, end: end_at), as: :json
            expect(response).to have_http_status(:unprocessable_entity)
            expect(client).not_to have_received(:update_event)
          end
        end

        it 'rejects booking and moving onto a closed day' do
          connection.connection_calendars.first.update!(working_days: [1])
          record = local_event(google_event_id: 'closed-day', start_at: Time.zone.parse('2030-01-14T10:00:00-05:00'),
                               end_at: Time.zone.parse('2030-01-14T10:30:00-05:00'))

          post "#{base_url}/events", headers: headers, params: event_params, as: :json
          expect(response).to have_http_status(:unprocessable_entity)
          patch "#{base_url}/events/#{record.google_event_id}", headers: headers, params: event_params, as: :json
          expect(response).to have_http_status(:unprocessable_entity)
          expect(client).not_to have_received(:create_event)
          expect(client).not_to have_received(:update_event)
        end

        it 'allows note and status edits without moving a slot outside current availability' do
          connection.connection_calendars.first.update!(hour_start: 12, working_days: [1])
          record = local_event(google_event_id: 'outside-hours', appointment_status: 'pending_confirmation')
          update_params = event_params(description: 'Updated note', appointment_status: 'confirmed')

          patch "#{base_url}/events/#{record.google_event_id}", headers: headers, params: update_params, as: :json

          expect(response).to have_http_status(:ok)
          expect(record.reload).to have_attributes(
            appointment_status: 'confirmed', invitation_text: 'Updated note', start_at: Time.zone.parse(slot_start)
          )
          expect(client).to have_received(:update_event).once
        end

        cancelled_update_statuses.each do |status|
          it "returns a clear localized error when editing a cancelled appointment with status #{status.inspect}" do
            record = local_event(google_event_id: 'patch-cancel', appointment_status: 'cancelled')
            update_params = status ? event_params(appointment_status: status) : event_params

            patch "#{base_url}/events/#{record.google_event_id}", headers: headers, params: update_params, as: :json

            expect(response).to have_http_status(:unprocessable_entity)
            expect(response.parsed_body['error']).to eq('La cita está cancelada y no se puede editar.')
            expect(client).not_to have_received(:update_event)
            expect(record.reload.appointment_status).to eq('cancelled')
          end
        end

        boundary_ranges.each do |start_time, end_time|
          it "accepts the exact boundary #{start_time}-#{end_time}" do
            post "#{base_url}/events",
                 headers: headers,
                 params: event_params(start: "2030-01-15T#{start_time}:00-05:00", end: "2030-01-15T#{end_time}:00-05:00"),
                 as: :json

            expect(response).to have_http_status(:ok)
          end
        end
      end
    end

    [nil, '', 1, true, [], {}, 'invalid', 'cancelled', 'rescheduled'].each do |status|
      it "rejects creation status #{status.inspect} before Google and persistence" do
        post "#{base_url}/events", headers: agent.create_new_auth_token, params: event_params(appointment_status: status), as: :json

        expect(response).to have_http_status(:unprocessable_entity)
        expect(response.parsed_body['error']).to eq(I18n.t('integration_apps.calendars.invalid_appointment_status', locale: :es))
        expect(client).not_to have_received(:create_event)
        expect(CalendarEvent.count).to eq(0)
      end
    end

    [nil, '', 1, true, [], {}, 'invalid', 'rescheduled'].each do |status|
      it "rejects update status #{status.inspect} without a remote or local change" do
        record = local_event(google_event_id: 'invalid-status')

        patch "#{base_url}/events/#{record.google_event_id}",
              headers: agent.create_new_auth_token, params: event_params(appointment_status: status), as: :json

        expect(response).to have_http_status(:unprocessable_entity)
        expect(response.parsed_body['error']).to eq(I18n.t('integration_apps.calendars.invalid_appointment_status', locale: :es))
        expect(client).not_to have_received(:update_event)
        expect(record.reload.appointment_status).to eq('none')
        expect(record.activities).to be_empty
      end
    end

    it 'requires a reason for PATCH cancellation' do
      record = local_event(google_event_id: 'patch-cancel')

      patch "#{base_url}/events/#{record.google_event_id}",
            headers: agent.create_new_auth_token, params: event_params(appointment_status: 'cancelled'), as: :json

      expect(response).to have_http_status(:unprocessable_entity)
      expect(response.parsed_body['error']).to eq(I18n.t('integration_apps.calendars.delete_note_required', locale: :es))
      expect(client).not_to have_received(:delete_event)
      expect(client).not_to have_received(:update_event)
    end

    it 'cancels through PATCH using the DELETE operation and its reason' do
      record = local_event(google_event_id: 'patch-cancel')

      patch "#{base_url}/events/#{record.google_event_id}",
            headers: agent.create_new_auth_token, params: event_params(appointment_status: 'cancelled', note: 'Customer request'), as: :json

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body['payload']).to include('deleted' => true, 'appointment_status' => 'cancelled', 'deleted_note' => 'Customer request')
      expect(record.reload).to have_attributes(deleted_at: be_present, deleted_by: agent)
      expect(client).to have_received(:delete_event)
      expect(client).not_to have_received(:update_event)
    end
  end

  describe 'POST /api/v1/accounts/:account_id/integrations/calendar_connections/events' do
    it 'books for an agent and marks the booking manual' do
      post "#{base_url}/events", headers: agent.create_new_auth_token, params: event_params(idempotency_key: 'k-1'), as: :json

      expect(response).to have_http_status(:ok)
      payload = response.parsed_body['payload']
      expect(payload).to include('summary' => 'Consulta', 'booking_source' => 'manual', 'calendar_id' => 'cal-1')
      expect(payload['contact']).to include('id' => contact.id)
    end

    it 'books for an AgentBot token and marks the booking ai' do
      post "#{base_url}/events", headers: bot_headers, params: event_params(idempotency_key: 'k-2'), as: :json

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body['payload']).to include('booking_source' => 'ai')
      expect(CalendarEvent.last.created_by).to be_nil
    end

    it 'returns the same event for a repeated idempotency key' do
      allow(client).to receive(:get_event) do |event_id:, **|
        record = connection.calendar_events.find_by!(google_event_id: event_id)
        { 'id' => event_id, 'etag' => record.etag, 'summary' => record.summary,
          'start' => { 'dateTime' => record.start_at.iso8601 }, 'end' => { 'dateTime' => record.end_at.iso8601 } }
      end
      2.times do
        post "#{base_url}/events", headers: agent.create_new_auth_token, params: event_params(idempotency_key: 'k-3'), as: :json

        expect(response).to have_http_status(:ok)
      end

      ids = CalendarEvent.where(idempotency_key: 'k-3').pluck(:google_event_id)
      expect(ids.size).to eq(1)
      expect(response.parsed_body['payload']['id']).to eq(ids.first)
      expect(client).to have_received(:create_event).once
      expect(client).to have_received(:get_event).with(calendar_id: 'cal-1', event_id: ids.first).once
    end

    it 'answers 422 with a slot_busy conflict when the time overlaps another event' do
      local_event(summary: 'Existing', created_by: admin,
                  start_at: Time.zone.parse('2030-01-15T10:15:00-05:00'), end_at: Time.zone.parse('2030-01-15T10:45:00-05:00'))

      post "#{base_url}/events", headers: agent.create_new_auth_token, params: event_params, as: :json

      expect(response).to have_http_status(:unprocessable_entity)
      body = response.parsed_body
      expect(body['code']).to eq('slot_busy')
      expect(body['conflict']).to include('reason' => 'overlap', 'summary' => 'Existing')
      expect(body['error']).to include('Existing', '10:15')
      expect(client).not_to have_received(:create_event)
    end

    it 'answers 422 when the calendar is not enabled' do
      post "#{base_url}/events", headers: agent.create_new_auth_token, params: event_params(calendar_id: 'other'), as: :json

      expect(response).to have_http_status(:unprocessable_entity)
      expect(response.parsed_body['error']).to eq(I18n.t('integration_apps.calendars.not_enabled'))
    end

    it 'answers 404 for a connection of another account' do
      other_connection = CalendarConnection.create!(
        account: create(:account), provider: 'google', email: 'other@example.com', refresh_token: 'refresh'
      )

      post "#{base_url}/events", headers: agent.create_new_auth_token, params: event_params(connection_id: other_connection.id), as: :json

      expect(response).to have_http_status(:not_found)
    end
  end

  describe 'PATCH /api/v1/accounts/:account_id/integrations/calendar_connections/events/:event_id' do
    it 'answers 412 when Google reports a stale etag' do
      allow(client).to receive(:update_event)
        .and_raise(Integrations::GoogleCalendar::Client::PreconditionFailed.new('stale', code: 412))

      patch "#{base_url}/events/stale-1", headers: agent.create_new_auth_token, params: event_params(etag: '"old"'), as: :json

      expect(response).to have_http_status(:precondition_failed)
      expect(response.parsed_body['error']).to eq(I18n.t('integration_apps.calendars.stale'))
    end

    it 'answers 423 when another user is editing the event' do
      Integrations::GoogleCalendar::EventLock.new(account_id: account.id, event_id: 'stale-1').acquire(admin)

      patch "#{base_url}/events/stale-1", headers: agent.create_new_auth_token, params: event_params, as: :json

      expect(response).to have_http_status(:locked)
      expect(response.parsed_body['error']).to include(admin.name)
    end
  end

  describe 'DELETE /api/v1/accounts/:account_id/integrations/calendar_connections/events/:event_id' do
    let(:event_id) { local_event(google_event_id: 'del-1', summary: 'To cancel').google_event_id }

    after { Redis::Alfred.delete(event_lock_key('del-1')) }

    it 'answers 422 when the note is missing' do
      delete "#{base_url}/events/#{event_id}", headers: agent.create_new_auth_token,
                                               params: { connection_id: connection.id, calendar_id: 'cal-1' }

      expect(response).to have_http_status(:unprocessable_entity)
      expect(response.parsed_body['error']).to eq(I18n.t('integration_apps.calendars.delete_note_required'))
      expect(client).not_to have_received(:delete_event)
    end

    it 'soft-deletes the event when a note is given' do
      delete "#{base_url}/events/#{event_id}", headers: agent.create_new_auth_token,
                                               params: { connection_id: connection.id, calendar_id: 'cal-1', note: 'customer cancelled' }

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body['payload']).to include('deleted' => true, 'deleted_note' => 'customer cancelled')
      expect(CalendarEvent.find_by(google_event_id: 'del-1').deleted_at).to be_present
    end
  end

  describe 'GET /api/v1/accounts/:account_id/integrations/calendar_connections/events' do
    it 'lists the kept events of a contact from the local table' do
      local_event(google_event_id: 'mine-1', contact: contact)
      local_event(google_event_id: 'mine-deleted', contact: contact, deleted_at: Time.current)
      local_event(google_event_id: 'not-mine', contact: create(:contact, account: account))

      get "#{base_url}/events", headers: agent.create_new_auth_token,
                                params: { connection_id: connection.id, contact_id: contact.id }

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body['payload'].pluck('id')).to eq(['mine-1'])
      expect(client).not_to have_received(:list_events)
    end

    it 'lists the events of a calendar window from Google' do
      allow(client).to receive(:list_events).and_return(
        [{ 'id' => 'ext-1', 'summary' => 'External', 'start' => { 'dateTime' => slot_start }, 'end' => { 'dateTime' => slot_end } }]
      )

      get "#{base_url}/events", headers: bot_headers,
                                params: { connection_id: connection.id, calendar_id: 'cal-1',
                                          time_min: '2030-01-15T00:00:00-05:00', time_max: '2030-01-15T23:59:59-05:00' }

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body['payload'].pluck('id')).to eq(['ext-1'])
    end
  end

  describe 'bot access limits' do
    it 'allows an AgentBot to list connections' do
      get base_url, headers: bot_headers

      expect(response).to have_http_status(:ok)
    end

    it 'does not allow an AgentBot to start the OAuth flow' do
      get "#{base_url}/oauth", headers: bot_headers

      expect(response).to have_http_status(:unauthorized)
    end

    it 'does not allow an AgentBot to take an event lock' do
      post "#{base_url}/events/some-event/lock", headers: bot_headers, params: { connection_id: connection.id }, as: :json

      expect(response).to have_http_status(:unauthorized)
    end

    it 'does not allow an AgentBot to change the enabled calendars' do
      patch "#{base_url}/#{connection.id}/calendars", headers: bot_headers,
                                                      params: { calendars: [{ external_id: 'cal-1', is_enabled: false }] }, as: :json

      expect(response).to have_http_status(:unauthorized)
    end
  end

  it 'exposes the calendar zone on both profile bootstrap and account refresh' do
    account.update!(settings: { reporting_timezone: 'Eastern Time (US & Canada)' })
    get '/api/v1/profile', headers: admin.create_new_auth_token
    expect(response.parsed_body.fetch('accounts').find { |item| item['id'] == account.id }.fetch('calendar_timezone')).to eq('America/New_York')

    get "/api/v1/accounts/#{account.id}", headers: admin.create_new_auth_token
    expect(response.parsed_body.fetch('calendar_timezone')).to eq('America/New_York')
  end

  it 'formats overlap errors in the account zone instead of a fixed offset' do
    account.update!(settings: { reporting_timezone: 'America/New_York' })
    local_event(start_at: Time.iso8601('2030-07-15T10:00:00-04:00'), end_at: Time.iso8601('2030-07-15T10:30:00-04:00'))

    post "#{base_url}/events", headers: agent.create_new_auth_token,
                               params: event_params(start: '2030-07-15T10:15:00-04:00', end: '2030-07-15T10:45:00-04:00'), as: :json

    expect(response).to have_http_status(:unprocessable_entity)
    expect(response.parsed_body.fetch('error')).to include('10:00', '10:30')
  end
end
