require 'rails_helper'

RSpec.describe Integrations::GoogleCalendar::CustomerNotice do
  let(:account) { create(:account, locale: 'es') }
  let(:user) { create(:user, account: account, role: :administrator) }
  let(:contact) { create(:contact, account: account, name: 'Ana Pérez') }
  let(:connection) do
    CalendarConnection.create!(
      account: account, provider: 'google', email: 'agenda@example.com', refresh_token: 'refresh',
      access_token: 'access', access_token_expires_at: 1.hour.from_now, connected_by: user
    )
  end
  let(:templates) do
    [{ 'name' => 'cita_cancelacion', 'language' => account.locale, 'status' => 'APPROVED', 'category' => 'UTILITY' }]
  end
  let(:channel) do
    create(:channel_whatsapp, account: account, provider: 'whatsapp_cloud', sync_templates: false, validate_provider_config: false,
                              provider_config: { 'business_account_id' => 'waba-1' }, message_templates: templates)
  end
  let(:conversation) { create(:conversation, account: account, inbox: channel.inbox, contact: contact) }
  let(:appointment) do
    CalendarEvent.create!(
      account: account, calendar_connection: connection, external_calendar_id: 'cal-1', google_event_id: 'g-1',
      summary: 'Consulta', start_at: Time.zone.parse('2030-01-15T10:00:00-05:00'), end_at: Time.zone.parse('2030-01-15T10:30:00-05:00'),
      conversation: conversation, contact: contact, created_by: user
    )
  end
  let(:outgoing) { conversation.messages.outgoing }
  let(:notice) do
    described_class.new(conversation: conversation, record: appointment, timezone: 'America/Guayaquil', sender: user,
                        template_name: Calendar::ActivationKit::CANCEL_TEMPLATE_NAME)
  end

  it 'sends resolved cancellation values and keeps the appointment identifier' do
    expect(notice.deliver!).to be(true)

    message = outgoing.last
    expect(message.additional_attributes).to include('calendar_event_id' => appointment.id)
    expect(message.additional_attributes['template_params']).to include(
      'name' => 'cita_cancelacion', 'language' => 'es', 'content_mode' => 'rendered',
      'processed_params' => { 'body' => { 'nombre' => 'Ana Pérez', 'cita' => 'Consulta', 'fecha' => '15/01/2030', 'hora' => '10:00' } }
    )
    expect(message.content).to include('fue cancelada')
    expect(message.sender).to eq(user)
  end

  it 'uses the English body and date format' do
    account.update!(locale: 'en')

    notice.deliver!

    expect(outgoing.last.content).to include('was cancelled', '01/15/2030', '10:00')
    expect(outgoing.last.additional_attributes['template_params']['language']).to eq('en')
  end

  it 'does not render contact or appointment text as Liquid' do
    contact.update!(name: '{{ account.name }}')
    appointment.update!(summary: '{{ contact.name }}')

    notice.deliver!

    expect(outgoing.last.content).to include('{{ account.name }}', '{{ contact.name }}')
  end

  %w[booking reschedule].each do |reason|
    it "previews a free #{reason} notice without looking up template buttons" do
      free_notice = described_class.new(conversation: conversation, record: appointment, timezone: 'America/Guayaquil', reason: reason)

      preview = free_notice.preview_template

      expect(preview.fetch('components').find { |component| component['type'] == 'BODY' }.fetch('text')).to include('{{cita}}')
      expect(preview.fetch('components').find { |component| component['type'] == 'BUTTONS' }.fetch('buttons')).to eq([])
    end
  end

  it 'does not use an approved confirmation template as a cancellation notice' do
    channel.update!(message_templates: templates.map { |template| template.merge('name' => 'cita_confirmacion') })

    expect(notice.deliver!).to be(false)
    expect(outgoing).to be_empty
  end

  it 'keeps the real canonical content visible without an approved template while delivery stays blocked' do
    channel.update!(message_templates: [])

    expect(notice.preview_template).to be_nil
    preview = notice.preview_content
    definition = Calendar::TemplateDefinitions.definition(:cancellation, 'es')

    expect(preview.fetch('components').find { |component| component['type'] == 'BODY' }.fetch('text')).to eq(definition.fetch(:body))
    expect(preview).not_to have_key('status')
    expect(notice.deliver!).to be(false)
    expect(outgoing).to be_empty
  end

  it 'previews the same canonical confirmation content before a WhatsApp destination exists without persisting one' do
    unsaved = account.conversations.new(contact: contact)
    preview_notice = described_class.new(conversation: unsaved, record: CalendarEvent.new,
                                         timezone: 'America/Guayaquil', reason: :confirmation)
    definition = Calendar::TemplateDefinitions.definition(:confirmation, 'es')

    preview = nil
    expect { preview = preview_notice.preview_content }.not_to(change { [Conversation.count, ContactInbox.count, Message.count] })

    expect(preview.fetch('components').find { |component| component['type'] == 'BODY' }.fetch('text')).to eq(definition.fetch(:body))
    buttons = preview.fetch('components').find { |component| component['type'] == 'BUTTONS' }.fetch('buttons')
    expect(buttons.pluck('text')).to eq(definition.fetch(:buttons))
    expect(preview).not_to have_key('status')
    expect(unsaved).to be_new_record
  end

  %w[PENDING REJECTED].each do |state|
    it "does not send a #{state} cancellation template" do
      channel.update!(message_templates: templates.map { |template| template.merge('status' => state) })

      expect(notice.deliver!).to be(false)
      expect(outgoing).to be_empty
    end
  end

  context 'with the reminder template' do
    let(:templates) do
      [{ 'name' => 'cita_recordatorio', 'language' => account.locale, 'status' => 'APPROVED', 'category' => 'UTILITY' }]
    end
    let(:notice) do
      described_class.new(conversation: conversation, record: appointment, timezone: 'America/Guayaquil',
                          template_name: Calendar::ActivationKit::REMINDER_TEMPLATE_NAME)
    end

    %w[es en].each do |locale|
      it "resolves all reminder variables in #{locale} and preserves delivery metadata" do
        account.update!(locale: locale)
        notice.deliver!(additional_attributes: { 'customer_reminder' => { 'attempt' => 1 } })
        expect(outgoing.last.additional_attributes).to include('calendar_event_id' => appointment.id,
                                                               'customer_reminder' => { 'attempt' => 1 })
        expect(outgoing.last.additional_attributes['template_params']).to include('name' => 'cita_recordatorio', 'language' => locale)
        values = outgoing.last.additional_attributes.dig('template_params', 'processed_params', 'body')
        expect(values).to include('nombre' => contact.name, 'cita' => 'Consulta', 'hora' => '10:00')
        expect(values['fecha']).to eq(locale == 'es' ? '15/01/2030' : '01/15/2030')
      end
    end
  end

  it 'does not send a reclassified legacy cancellation' do
    channel.update!(message_templates: templates.map { |template| template.merge('category' => 'MARKETING') })
    expect(notice.deliver!).to be(false)
    expect(outgoing).to be_empty
  end

  context 'with an explicitly linked cancellation resource' do
    let(:templates) do
      [{ 'id' => 'cancel-v2', 'name' => 'cancelacion_v2', 'language' => 'es', 'status' => 'APPROVED', 'category' => 'UTILITY',
         'parameter_format' => 'NAMED', 'components' => [
           { 'type' => 'BODY', 'text' => 'Cancelada: {{nombre}}, {{cita}}, {{fecha}}, {{hora}}.' }
         ] }]
    end
    let(:resources) { Calendar::TemplateResources.new(account: account, function: :cancellation, language: 'es', channel: channel) }

    it 'uses the bound name and snapshots identity, version, variables and resolved appointment values' do
      resource = resources.link!(template_name: 'cancelacion_v2', remote_template_id: 'cancel-v2')
      expect(notice.deliver!).to be(true)
      message = outgoing.last
      expect(message.additional_attributes.dig('template_params', 'name')).to eq('cancelacion_v2')
      expect(message.content_attributes['calendar_template_resource']).to include(
        'resource_id' => resource.id, 'version' => resource.contract_snapshot['version'],
        'variables' => %w[nombre cita fecha hora], 'actions' => {}, 'remote_template_id' => 'cancel-v2'
      )
      expect(message.additional_attributes.dig('template_params', 'processed_params', 'body')).to include('cita' => appointment.summary)
      expect(notice.preview_content).to eq(notice.preview_template)
      expect(notice.preview_content.fetch('components').find { |component| component['type'] == 'BODY' }.fetch('text'))
        .to eq('Cancelada: {{nombre}}, {{cita}}, {{fecha}}, {{hora}}.')
    end

    it 'does not send or silently select a legacy template after recategorization' do
      resources.link!(template_name: 'cancelacion_v2', remote_template_id: 'cancel-v2')
      channel.update!(message_templates: [templates.first.merge('category' => 'MARKETING')])
      expect(notice.deliver!).to be(false)
      expect(outgoing).to be_empty
    end
  end

  describe 'unified customer delivery' do
    around { |example| travel_to(Time.utc(2030, 1, 14, 15)) { example.run } }

    let(:templates) do
      Calendar::TemplateDefinitions::FUNCTIONS.map do |function, name|
        definition = Calendar::TemplateDefinitions.definition(function, 'es')
        { 'name' => name, 'language' => 'es', 'status' => 'APPROVED', 'category' => 'UTILITY', 'parameter_format' => 'NAMED',
          'components' => [{ 'type' => 'BODY', 'text' => definition[:body] },
                           { 'type' => 'BUTTONS', 'buttons' => definition[:buttons].map { |text| { 'type' => 'QUICK_REPLY', 'text' => text } } }] }
      end
    end
    let(:notice) do
      described_class.new(conversation: conversation, record: appointment, timezone: 'America/Guayaquil', reason: :confirmation)
    end
    let!(:incoming) do
      create(:message, account: account, conversation: conversation, message_type: :incoming, sender: contact, created_at: 1.hour.ago)
    end
    let(:requests) { [] }
    let(:endpoint) { %r{https://graph.facebook.com/[^/]+/[^/]+/messages} }

    before do
      channel.update!(provider_config: channel.provider_config.merge('phone_number_id' => 'notice-phone'))
      conversation.contact_inbox.update!(source_id: '593999999999')
      stub_request(:post, endpoint).to_return do |request|
        requests << JSON.parse(request.body)
        { status: 200, body: { messages: [{ id: 'wamid-notice' }] }.to_json, headers: { 'Content-Type' => 'application/json' } }
      end
    end

    it 'queues one resolved interactive message for repeated requests' do
      appointment.update!(appointment_status: 'pending_confirmation')
      2.times { expect(notice.deliver!).to be(true) }
      expect(outgoing.count).to eq(1)
      message = outgoing.last
      expect(message.content_type).to eq('input_select')
      expect(message.additional_attributes['template_params']).to be_nil
      expect(message.content_attributes['items']).to eq(%w[Confirmar Reagendar Cancelar].map { |text| { 'value' => text, 'title' => text } })
      expect(notice.chat_text).to eq(message.content)
    end

    it 'sends once through the job and accepts its correlated interactive reply' do
      appointment.update!(appointment_status: 'pending_confirmation')
      notice.deliver!
      message = outgoing.last
      2.times { SendReplyJob.perform_now(message.id) }
      expect(requests.size).to eq(1)
      expect(requests.first['type']).to eq('interactive')
      expect(requests.first.dig('interactive', 'action')).to be_a(Hash)

      payload = {
        contacts: [{ profile: { name: contact.name }, wa_id: conversation.contact_inbox.source_id }],
        messages: [{ from: conversation.contact_inbox.source_id, id: 'wamid-notice-answer', timestamp: Time.current.to_i.to_s,
                     type: 'interactive', context: { id: 'wamid-notice' },
                     interactive: { type: 'button_reply', button_reply: { id: 'Confirmar', title: 'Confirmar' } } }]
      }.with_indifferent_access
      Whatsapp::IncomingMessageService.new(inbox: channel.inbox, params: payload).perform
      expect(appointment.reload.appointment_status).to eq('confirmed')
      expect(conversation.messages.incoming.last.content).to eq('Confirmar')
    ensure
      Redis::Alfred.delete('MESSAGE_SOURCE_KEY::wamid-notice-answer')
    end

    [24.hours - 1.second, 24.hours, 24.hours + 1.second].each do |age|
      it "uses a strict 24 hour boundary at #{age} seconds" do
        incoming.update!(created_at: Time.current - age)
        notice.deliver!
        expect(outgoing.last.additional_attributes['template_params'].present?).to eq(age >= 24.hours)
      end
    end

    it 'does not count outgoing traffic as opening the window' do
      incoming.destroy!
      create(:message, account: account, conversation: conversation, message_type: :outgoing)
      notice.deliver!
      message = outgoing.find_by!("additional_attributes ->> 'calendar_event_id' = ?", appointment.id.to_s)
      expect(message.additional_attributes.dig('template_params', 'name')).to eq('cita_confirmacion')
    end

    it 'uses the same message for a window that closes while queued' do
      notice.deliver!
      message = outgoing.last
      incoming.update!(created_at: 24.hours.ago)
      expect { SendReplyJob.perform_now(message.id) }.not_to change(Message, :count)
      expect(requests.map { |request| request['type'] }).to eq(['template'])
      expect(message.reload.source_id).to eq('wamid-notice')
    end

    it 'falls back only on Meta 131047 and preserves content, variables and id' do
      notice.deliver!
      message = outgoing.last
      content = message.content
      stub_request(:post, endpoint).to_return(
        { status: 400, body: { error: { code: 131_047, message: 'Window closed' } }.to_json, headers: { 'Content-Type' => 'application/json' } },
        { status: 200, body: { messages: [{ id: 'wamid-fallback' }] }.to_json, headers: { 'Content-Type' => 'application/json' } }
      )
      expect { SendReplyJob.perform_now(message.id) }.not_to change(Message, :count)
      expect(message.reload).to have_attributes(source_id: 'wamid-fallback', content: content)
      expect(message.additional_attributes.dig('template_params', 'processed_params', 'body', 'cita')).to eq(appointment.summary)
      expect(message.content_attributes['items']).to be_nil
      expect(a_request(:post, endpoint)).to have_been_made.twice
    end

    it 'does not fall back for an unrelated provider error' do
      notice.deliver!
      stub_request(:post, endpoint).to_return(
        status: 400, body: { error: { code: 131_026, message: 'Undeliverable' } }.to_json,
        headers: { 'Content-Type' => 'application/json' }
      )
      SendReplyJob.perform_now(outgoing.last.id)
      expect(outgoing.last).to be_failed
      expect(outgoing.last.additional_attributes['template_params']).to be_nil
      expect(a_request(:post, endpoint)).to have_been_made.once
    end

    it 'never resends after a provider id exists, including a later failed status' do
      notice.deliver!
      outgoing.last.update!(source_id: 'wamid-already-accepted', status: :failed)
      SendReplyJob.perform_now(outgoing.last.id)
      expect(requests).to be_empty
    end

    it 'keeps cancellation buttonless and rescheduling free only' do
      cancellation = described_class.new(conversation: conversation, record: appointment, timezone: 'America/Guayaquil', reason: :cancellation)
      expect(cancellation.deliver!).to be(true)
      expect(outgoing.last.content_attributes['items']).to be_nil
      expect(outgoing.last.content_attributes.dig('calendar_template_resource', 'actions')).to eq({})
      reschedule = described_class.new(conversation: conversation, record: appointment, timezone: 'America/Guayaquil', reason: :reschedule)
      expect(reschedule.deliver!).to be(true)
      incoming.update!(created_at: 24.hours.ago)
      appointment.update!(start_at: appointment.start_at + 1.day, end_at: appointment.end_at + 1.day)
      expect(reschedule.deliver!).to be(false)
    end

    it 'rejects a button whose correlated appointment belongs to another conversation' do
      appointment.update!(appointment_status: 'pending_confirmation')
      notice.deliver!
      other = create(:conversation, account: account, inbox: channel.inbox)
      forged = create(:message, account: account, conversation: other, message_type: :incoming, content: 'Confirmar',
                                content_attributes: { 'in_reply_to' => outgoing.last.id })
      Calendar::TemplateButtonReply.new(forged).perform
      expect(appointment.reload.appointment_status).to eq('pending_confirmation')
    end

    it 'allows a canonical free confirmation inside the window without an installed template' do
      appointment.update!(appointment_status: 'pending_confirmation')
      channel.update!(message_templates: [])

      expect(notice.preview_template.dig('components', 0, 'text')).to include('{{nombre}}', '{{cita}}')
      expect(notice.preview_template.dig('components', 1, 'buttons').pluck('text')).to eq(%w[Confirmar Reagendar Cancelar])
      expect(notice.deliver!).to be(true)
      expect(outgoing.last.additional_attributes['template_params']).to be_nil
      expect(outgoing.last.content_attributes.dig('calendar_template_resource', 'actions').keys).to eq(%w[Confirmar Reagendar Cancelar])
    end

    it 'does not apply a button reply to the latest notice when explicit context is unresolved' do
      appointment.update!(appointment_status: 'pending_confirmation')
      notice.deliver!
      payload = {
        contacts: [{ profile: { name: contact.name }, wa_id: conversation.contact_inbox.source_id }],
        messages: [{ from: conversation.contact_inbox.source_id, id: 'wamid-unresolved-context',
                     timestamp: Time.current.to_i.to_s, type: 'interactive',
                     context: { id: 'wamid-from-another-chat' },
                     interactive: { type: 'button_reply', button_reply: { id: 'Cancelar', title: 'Cancelar' } } }]
      }.with_indifferent_access
      Whatsapp::IncomingMessageService.new(inbox: channel.inbox, params: payload).perform

      expect(appointment.reload.appointment_status).to eq('pending_confirmation')
      expect(conversation.messages.incoming.find_by!(source_id: 'wamid-unresolved-context').content).to eq('Cancelar')
    ensure
      Redis::Alfred.delete('MESSAGE_SOURCE_KEY::wamid-unresolved-context')
    end

    it 'uses each persisted time-change revision once, including a return to an earlier slot' do
      reschedule = described_class.new(
        conversation: conversation, record: appointment, timezone: 'America/Guayaquil', reason: :reschedule
      )
      %w[11:00 12:00 11:00].each do |time|
        start_at = Time.zone.parse("2030-01-15T#{time}:00-05:00")
        before = appointment.start_at
        appointment.update!(start_at: start_at, end_at: start_at + 30.minutes)
        appointment.activities.create!(
          account: account, action: 'updated', user: user,
          details: { 'start_at' => [before.iso8601, start_at.iso8601] }
        )

        expect(reschedule.deliver!).to be(true)
      end

      expect(outgoing.count).to eq(3)
      expect(reschedule.deliver!).to be(true)
      expect(outgoing.count).to eq(3)
    end
  end
end
