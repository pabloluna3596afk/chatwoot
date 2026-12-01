require 'rails_helper'

RSpec.describe Captain::Copilot::Resources::Contacts do
  let(:account) { create(:account) }
  let(:user) { create(:user, :administrator, account: account) }
  let(:assistant) { create(:captain_assistant, account: account) }
  let(:resource) { Captain::Copilot::Resources::Contacts.new(account: account, user: user) }
  let!(:eligible) do
    create(:custom_attribute_definition, account: account, attribute_model: :contact_attribute,
                                         attribute_display_type: :text, ai_eligible: true)
  end
  let!(:private_definition) do
    create(:custom_attribute_definition, account: account, attribute_model: :contact_attribute, attribute_display_type: :text)
  end
  let(:contact) { create(:contact, :with_email, account: account) }

  before do
    contact.update!(custom_attributes: { eligible.attribute_key => 'eligible-individual-value',
                                         private_definition.attribute_key => 'private-individual-value' })
  end

  it 'lists only eligible definitions and exposes no legacy custom attribute paths' do
    definitions = Captain::Tools::Copilot::ListCustomAttributesService.new(assistant, user: user).execute(resource: 'contacts')
    expect(definitions.map { |definition| definition[:definition_id] }).to eq([eligible.id])
    schema = Captain::Tools::Copilot::DescribeSchemaService.new(assistant, user: user).execute(resource: 'contacts')
    expect(schema[:custom_attributes].map { |definition| definition[:definition_id] }).to eq([eligible.id])
    expect(resource.describe[:json_keys]).not_to have_key('custom_attributes')
    expect { resource.normalize({ attributes: { "custom_attributes.#{eligible.attribute_key}" => 'eligible-individual-value' } }) }
      .to raise_error(ArgumentError)
    expect { resource.normalize({ not_empty: ["custom_attributes.#{private_definition.attribute_key}"] }) }
      .to raise_error(ArgumentError)
    aggregate = Captain::Copilot::Aggregation.new(resource, resource.scope, time_zone: 'UTC', date_field: 'created_at')
    expect { aggregate.call(measure: 'count', group_by: ["custom_attributes.#{eligible.attribute_key}"]) }
      .to raise_error(ArgumentError)
  end

  it 'omits all individual values in detail and search while preserving the shared formatter default' do
    detail = Captain::Tools::Copilot::GetContactService.new(assistant, user: user).execute(contact_id: contact.id)
    search = Captain::Tools::Copilot::SearchContactsService.new(assistant, user: user).execute(email: contact.email)
    conversation = create(:conversation, account: account, contact: contact)
    conversation.update!(custom_attributes: { 'conversation_private' => 'conversation-individual-value' })
    formatted = conversation.to_llm_text(include_contact_details: true, exclude_custom_attributes: true)
    [detail, search, formatted].each do |text|
      expect(text).not_to include('eligible-individual-value', 'private-individual-value', 'conversation-individual-value')
    end
    expect(contact.to_llm_text).to include('eligible-individual-value', 'private-individual-value')
  end

  it 'does not include visitors when deriving contacts from a saved conversation set' do
    visitor = create(:contact, account: account, name: nil, email: nil, phone_number: nil)
    conversations = [contact, visitor].map { |person| create(:conversation, account: account, contact: person) }
    thread = create(:captain_copilot_thread, account: account, user: user)
    source = CopilotRun::Collection.create!(account: account, user: user, copilot_thread: thread, status: :completed,
                                            context: { resource: 'conversations', selected_ids: conversations.map(&:id),
                                                       as_of: Time.current.iso8601 })
    expect(resource.matching(resource.normalize({}), as_of: Time.current, source: source).pluck(:id)).to eq([contact.id])
  end
end
