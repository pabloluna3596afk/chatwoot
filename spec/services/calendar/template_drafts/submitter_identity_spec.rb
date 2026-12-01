require 'rails_helper'

RSpec.describe Calendar::TemplateDrafts::Submitter do
  let(:account) { create(:account, locale: 'es') }
  let(:actor) { create(:user, account: account, role: :administrator) }
  let(:source) { account.whatsapp_template_drafts.find_by!(name: 'cita_confirmacion', waba_id: nil) }
  let(:channel) do
    create(:channel_whatsapp, account: account, provider: 'whatsapp_cloud', sync_templates: false, validate_provider_config: false,
                              provider_config: { 'business_account_id' => 'destination-waba' }, message_templates: [])
  end
  let(:waba_id) { channel.provider_config.fetch('business_account_id') }
  let(:endpoint) { "https://graph.facebook.com/v22.0/#{waba_id}/message_templates" }
  let(:submitter) do
    described_class.new(account: account, actor: actor, functions: ['confirmation'], waba_ids: [waba_id])
  end
  let(:copy) do
    create(:whatsapp_template_draft, account: account, name: source.name, language: source.language, category: source.category,
                                     definition: source.definition, parameter_format: source.parameter_format,
                                     source_draft: source, preferred_channel: channel, waba_id: waba_id)
  end
  let(:submission) { Whatsapp::SubmitTemplateDraftService.new(copy, actor, copy.lock_version).perform }
  let(:remote) do
    submission.snapshot.fetch('payload').merge('id' => 'meta-destination', 'status' => 'PENDING')
  end
  let(:resource) { account.calendar_template_resources.find_by!(function: 'confirmation', language: 'es', waba_id: waba_id) }
  let(:sync) { Whatsapp::TemplateWabaSyncService.new(account, waba_id) }

  before do
    # Reproduce preparation before any WhatsApp channel exists.
    Calendar::TemplateDrafts::Provisioner.new(account: account).perform
    channel
  end

  it 'prepares the copy before submission, keeps it pending, and links its approved remote identity after full sync' do
    attempt = submitter.perform.fetch(:submissions).sole
    expect(resource).to have_attributes(status: 'pending', whatsapp_template_draft_id: attempt.whatsapp_template_draft_id)
    expect(attempt.whatsapp_template_draft.source_draft_id).to eq(source.id)
    pending = attempt.snapshot.fetch('payload').merge('id' => 'meta-destination', 'status' => 'PENDING')
    stub_request(:get, endpoint).with(query: hash_including('name' => source.name))
                                .to_return(status: 200, body: { data: [] }.to_json, headers: { 'Content-Type' => 'application/json' })
    post = stub_request(:post, endpoint).to_return(status: 200, body: pending.to_json,
                                                   headers: { 'Content-Type' => 'application/json' })
    Whatsapp::TemplateSubmissionService.new(attempt).perform
    stub_request(:get, endpoint).with(query: hash_excluding('name'))
                                .to_return(status: 200, body: { data: [pending] }.to_json, headers: { 'Content-Type' => 'application/json' })
    sync.perform
    expect(resource.reload.status).to eq('pending')

    approved = pending.merge('status' => 'APPROVED')
    stub_request(:get, 'https://graph.facebook.com/v22.0/meta-destination')
      .with(query: hash_including('fields'))
      .to_return(status: 200, body: approved.to_json, headers: { 'Content-Type' => 'application/json' })
    Whatsapp::TemplateSubmissionService.new(attempt).perform(refresh: true)
    stub_request(:get, endpoint).with(query: hash_excluding('name'))
                                .to_return(status: 200, body: { data: [approved] }.to_json, headers: { 'Content-Type' => 'application/json' })
    sync.perform

    expect(resource.reload).to have_attributes(status: 'linked', remote_template_id: 'meta-destination',
                                               whatsapp_template_draft_id: attempt.whatsapp_template_draft_id)
    expect(source.submissions).to be_empty
    expect(account.calendar_template_resources.find_by!(function: 'confirmation', waba_id: nil).status).to eq('pending')
    expect(post).to have_been_requested.once
  end

  it 'repairs a previously sent direct copy before returning already_submitted' do
    submission.update!(status: 'submitted', remote_status: 'PENDING', remote_id: 'meta-destination')

    result = submitter.perform

    expect(result.fetch(:skipped)).to include(hash_including(reason: 'already_submitted'))
    expect(resource).to have_attributes(status: 'pending', whatsapp_template_draft_id: copy.id)
    expect(submission.reload.request_count).to eq(0)
  end

  it 'reconciles old copies twice without duplicates or POSTs and shares one identity between two inboxes' do
    second = create(:channel_whatsapp, account: account, provider: 'whatsapp_cloud', sync_templates: false, validate_provider_config: false,
                                       provider_config: channel.provider_config, message_templates: [])
    create(:inbox, account: account, channel: channel)
    create(:inbox, account: account, channel: second)
    submission.update!(status: 'submitted', remote_status: 'APPROVED', remote_id: 'meta-destination')
    approved = remote.merge('status' => 'APPROVED')
    stub_request(:get, endpoint).with(query: hash_including('limit' => '100')).to_return(status: 200, body: { data: [approved] }.to_json,
                                                                                         headers: { 'Content-Type' => 'application/json' })
    expect { 2.times { sync.perform } }.to change { account.calendar_template_resources.count }.by(1)

    expect(resource).to have_attributes(status: 'linked', whatsapp_template_draft_id: copy.id)
    expect(channel.reload.message_templates).to eq(second.reload.message_templates)
    expect(submitter.perform.fetch(:submissions)).to be_empty
    expect(account.whatsapp_template_drafts.where(source_draft_id: source.id).count).to eq(1)
    expect(WebMock).not_to have_requested(:post, /graph.facebook.com/)
  end

  it 'recovers historical pending resources still pointing at the original without WABA or remote identity' do
    original_resource = account.calendar_template_resources.find_by!(function: 'confirmation', waba_id: nil)
    expect(original_resource).to have_attributes(status: 'pending', remote_template_id: nil, whatsapp_template_draft_id: source.id)
    submission.update!(status: 'submitted', remote_status: 'APPROVED', remote_id: 'meta-destination')
    sibling = create(:channel_whatsapp, account: account, provider: 'whatsapp_cloud', sync_templates: false,
                                        validate_provider_config: false, provider_config: channel.provider_config)
    sibling.update!(provider_config: channel.provider_config)
    approved = remote.merge('status' => 'APPROVED')
    stub_request(:get, endpoint).with(query: hash_including('limit' => '100')).to_return(
      status: 200, body: { data: [approved] }.to_json, headers: { 'Content-Type' => 'application/json' }
    )
    source_attributes = original_resource.attributes

    expect { 2.times { sync.perform } }.not_to change(WhatsappTemplateSubmission, :count)

    expect(resource).to have_attributes(status: 'linked', waba_id: waba_id, remote_template_id: 'meta-destination',
                                        whatsapp_template_draft_id: copy.id)
    expect(original_resource.reload.attributes).to eq(source_attributes)
    expect(channel.reload.message_templates).to eq(sibling.reload.message_templates)
    expect(Calendar::TemplateDrafts::Status.new(account: account).perform.dig('results', 'confirmation', 'aggregate_state')).to eq('usable')
    expect(WebMock).not_to have_requested(:post, /graph.facebook.com/)
  end

  it 'preserves an explicit incompatible selection instead of adopting an approved copy' do
    submission.update!(status: 'submitted', remote_status: 'APPROVED', remote_id: 'meta-destination')
    selection = Calendar::TemplateResources.new(account: account, function: 'confirmation', language: 'es', channel: channel)
                                           .link!(template_name: 'manual-selection', remote_template_id: 'manual-remote')
    previous = selection.attributes
    stub_request(:get, endpoint).with(query: hash_including('limit' => '100')).to_return(
      status: 200, body: { data: [remote.merge('status' => 'APPROVED')] }.to_json,
      headers: { 'Content-Type' => 'application/json' }
    )
    2.times { sync.perform }
    submitter.perform

    expect(selection.reload.attributes).to eq(previous)
    expect(selection.status).to eq('incompatible')
    expect(WebMock).not_to have_requested(:post, /graph.facebook.com/)
  end

  it 'isolates other WABAs, languages, accounts, and unrelated duplicates' do
    copy
    other_channel = create(:channel_whatsapp, account: account, provider: 'whatsapp_cloud', sync_templates: false, validate_provider_config: false,
                                              provider_config: { 'business_account_id' => 'other-waba' }, message_templates: [])
    other_channel.update!(provider_config: other_channel.provider_config.merge('business_account_id' => 'other-waba'))
    create(:whatsapp_template_draft, account: account, source_draft: source, name: source.name, language: 'es',
                                     waba_id: 'other-waba', preferred_channel: other_channel)
    create(:whatsapp_template_draft, account: account, source_draft: source, name: source.name, language: 'en', waba_id: waba_id)
    foreign_channel = create(:channel_whatsapp, provider: 'whatsapp_cloud', sync_templates: false, validate_provider_config: false,
                                                provider_config: channel.provider_config)
    foreign_source = create(:whatsapp_template_draft, account: foreign_channel.account, name: source.name, language: 'es')
    create(:whatsapp_template_draft, account: foreign_channel.account, source_draft: foreign_source, name: source.name,
                                     language: 'es', waba_id: waba_id)
    create(:whatsapp_template_draft, account: account, source_draft: source, name: 'generic_duplicate', language: 'es', waba_id: waba_id)

    Calendar::TemplateDrafts::AutoLinker.new(account: account, waba_id: waba_id).perform

    expect(resource).to have_attributes(status: 'pending', whatsapp_template_draft_id: copy.id)
    expect(account.calendar_template_resources.where.not(waba_id: nil).count).to eq(1)
    expect(WebMock).not_to have_requested(:post, /graph.facebook.com/)
  end
end
