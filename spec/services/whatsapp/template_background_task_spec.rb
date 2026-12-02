require 'rails_helper'

RSpec.describe Whatsapp::TemplateBackgroundTask do
  it 'links review notifications to the concrete draft instead of a name search' do
    draft = create(:whatsapp_template_draft)
    submission = draft.submissions.create!(account: draft.account, revision: 0, waba_id: 'waba-1', name: draft.name,
                                           language: draft.language, snapshot: { 'demo' => true }, payload_digest: 'digest', status: 'submitted')

    route = described_class.task_payload(submission).dig(:link, :route)
    expect(route).to eq(name: 'settings_templates', params: { accountId: draft.account_id }, query: { draft: draft.id.to_s })
  end
end
