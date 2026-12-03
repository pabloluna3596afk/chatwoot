require 'rails_helper'

RSpec.describe Captain::Copilot::AttributeSchema do
  let(:account) { create(:account) }
  let(:user) { create(:user, :administrator, account: account) }
  let(:assistant) { create(:captain_assistant, account: account) }
  let(:resource) { Captain::Copilot::Resources.build('contacts', account: account, user: user) }
  let(:schema) { described_class.new(resource) }
  let(:thread) { create(:captain_copilot_thread, account: account, user: user, assistant: assistant) }
  let(:run) { CopilotRun::Turn.create!(account: account, user: user, copilot_thread: thread) }

  it 'discovers more than 100 definitions in stable pages, excluding ineligible and sensitive metadata before pagination' do
    definitions = create_list(:custom_attribute_definition, 103, account: account, attribute_model: 'contact_attribute', ai_eligible: true)
    definitions.last.update!(attribute_key: 'ingresos.año')
    create(:custom_attribute_definition, account: account, attribute_model: 'contact_attribute', ai_eligible: false)
    create(:custom_attribute_definition, account: account, attribute_model: 'contact_attribute', ai_eligible: true, attribute_key: 'access_token')
    create(:custom_attribute_definition, account: account, attribute_model: 'contact_attribute', attribute_display_type: 'multi_list')
    create(:custom_attribute_definition, account: create(:account), attribute_model: 'contact_attribute', ai_eligible: true)

    create(:contact, account: account, custom_attributes: { definitions.first.attribute_key => 987_654_321 })

    first = schema.page
    second = schema.page(cursor: first[:next_cursor])
    third = schema.page(cursor: second[:next_cursor])
    expect(first.to_json).not_to include('987654321')
    expect([first, second, third]).to match([
                                              a_hash_including(total: 103, has_more: true, next_cursor: definitions[49].id),
                                              a_hash_including(total: 103, has_more: true, next_cursor: definitions[99].id),
                                              a_hash_including(total: 103, has_more: false, next_cursor: nil)
                                            ])
    expect([first, second, third].map { |page| page[:custom_attributes].size }).to eq([50, 50, 3])
    expect([first, second, third].flat_map { |page| page[:custom_attributes].pluck(:definition_id) }).to eq(definitions.map(&:id))
    expect(third[:custom_attributes].last).to include(key: 'ingresos.año', reference: { definition_id: definitions.last.id })
    expect(schema.page(cursor: definitions.last.id)).to include(custom_attributes: [], total: 103, has_more: false, next_cursor: nil)
  end

  it 'continues discovery at the same cursor through all three entry points' do
    stub_const('Captain::Copilot::AttributeSchema::PAGE_SIZE', 1)
    definitions = create_list(:custom_attribute_definition, 2, account: account, attribute_model: 'contact_attribute', ai_eligible: true)
    cursor = schema.page[:next_cursor]
    expected = schema.page(cursor: cursor)
    list = Captain::Tools::Copilot::ListCustomAttributesService.new(assistant, user: user)
    describe = Captain::Tools::Copilot::DescribeSchemaService.new(assistant, user: user)
    data = Captain::Tools::Copilot::GetDataService.new(assistant, user: user, run: run, lease_token: run.claim)
    expect(expected[:custom_attributes].pluck(:definition_id)).to eq([definitions.last.id])
    expect(list.execute(resource: 'contacts', cursor: cursor)).to eq(expected)
    expect(describe.execute(resource: 'contacts', cursor: cursor).slice(*expected.keys)).to eq(expected)
    expect(data.execute(resource: 'contacts', describe: true, cursor: cursor).slice(*expected.keys)).to eq(expected)
  end

  it 'shares reference, types, units and typed operators across all three entry points' do
    unit = create(:custom_attribute_definition, account: account, attribute_model: 'contact_attribute', ai_eligible: true,
                                                attribute_display_type: 'list', attribute_values: %w[USD EUR])
    amount = create(:custom_attribute_definition, account: account, attribute_model: 'contact_attribute', ai_eligible: true,
                                                  attribute_display_type: 'currency', analytics_unit_attribute: unit)
    expected = schema.page
    list = Captain::Tools::Copilot::ListCustomAttributesService.new(assistant, user: user).execute(resource: 'contacts')
    describe = Captain::Tools::Copilot::DescribeSchemaService.new(assistant, user: user).execute(resource: 'contacts')
    data = Captain::Tools::Copilot::GetDataService.new(assistant, user: user, run: run, lease_token: run.claim)
                                                  .execute(resource: 'contacts', describe: true)
    expect(list).to eq(expected)
    expect(describe.slice(*expected.keys)).to eq(expected)
    expect(data.slice(*expected.keys)).to eq(expected)
    expect(expected[:custom_attributes].last).to include(definition_id: amount.id, analytics_unit_attribute_id: unit.id,
                                                         operators: %w[eq not_eq present missing gt gte lt lte])
    expect(expected[:custom_attributes].first).to include(values: %w[USD EUR], measures: %w[count count_present],
                                                          operators: %w[eq not_eq present missing])
  end

  it 'permits discovery for partial conversation permissions but denies contacts and foreign users' do
    role = create(:custom_role, account: account, permissions: ['conversation_participating_manage'])
    AccountUser.find_by!(account: account, user: user).update!(custom_role: role)
    definition = create(:custom_attribute_definition, account: account, ai_eligible: true)
    list = Captain::Tools::Copilot::ListCustomAttributesService.new(assistant, user: user)
    describe = Captain::Tools::Copilot::DescribeSchemaService.new(assistant, user: user)

    expect(list.execute(resource: 'conversations')[:custom_attributes].pluck(:definition_id)).to eq([definition.id])
    expect(describe.execute(resource: 'conversations')[:custom_attributes].pluck(:definition_id)).to eq([definition.id])
    expect(list.execute(resource: 'contacts')).to have_key(:error)
    expect(describe.execute(resource: 'contacts')).to have_key(:error)
    expect { schema.page }.to raise_error(ArgumentError, 'Resource access is required')
    foreign = create(:user, :administrator, account: create(:account))
    foreign_resource = Captain::Copilot::Resources.build('contacts', account: account, user: foreign)
    expect { described_class.new(foreign_resource).page }.to raise_error(ArgumentError, 'Account membership is required')
  end

  it 'returns explicit empty pagination and rejects malformed cursors' do
    expect(schema.page).to include(custom_attributes: [], total: 0, has_more: false, next_cursor: nil)
    ['1', 0, -1, 1.5].each do |cursor|
      expect { schema.page(cursor: cursor) }.to raise_error(ArgumentError, 'cursor must be a positive integer definition ID')
    end
  end
end
