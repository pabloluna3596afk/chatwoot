require 'rails_helper'

RSpec.describe Calendar::TemplateResources do
  let(:account) { create(:account, locale: 'es') }
  let(:channel) do
    create(:channel_whatsapp, account: account, provider: 'whatsapp_cloud', sync_templates: false, validate_provider_config: false)
  end
  let(:draft) do
    create(:whatsapp_template_draft, account: account, waba_id: channel.provider_config.fetch('business_account_id'))
  end
  let(:service) { described_class.new(account: account, function: 'confirmation', language: 'es', channel: channel) }

  it 'preserves an incompatible selection under the write lock even if it refers to the same draft and remote ID' do
    resource = service.link!(template_name: draft.name, remote_template_id: 'missing-remote', draft: draft)
    previous = resource.attributes

    service.link!(template_name: 'replacement', remote_template_id: 'missing-remote', draft: draft, preserve_existing: true)

    expect(resource.reload.attributes).to eq(previous)
  end

  it 'preserves another pending draft selected before the automatic link obtains the write lock' do
    selected = create(:whatsapp_template_draft, account: account, waba_id: draft.waba_id)
    resource = service.prepare!(template_name: selected.name, draft: selected)
    previous = resource.attributes

    service.link!(template_name: draft.name, remote_template_id: 'remote-copy', draft: draft, preserve_existing: true)

    expect(resource.reload.attributes).to eq(previous)
  end
end
