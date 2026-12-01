require 'rails_helper'

RSpec.describe Contacts::FilterService do
  let(:account) { create(:account) }
  let(:user) { create(:user, account: account) }
  let(:condition) do
    { attribute_key: 'choices', attribute_model: 'custom', custom_attribute_type: 'contact_attribute',
      filter_operator: operator, values: %w[VIP Regular], query_operator: nil }
  end

  let(:samples) { { both: %w[VIP Regular], one: ['VIP'], other: ['Other'], empty: [], null: nil, scalar: 'VIP' } }

  before do
    create(:custom_attribute_definition, account: account, attribute_model: 'contact_attribute', attribute_key: 'choices',
                                         attribute_display_type: 'multi_list', attribute_values: %w[VIP Regular Other])
  end

  {
    'equal_to' => %w[both],
    'not_equal_to' => %w[one other empty absent null scalar],
    'contains' => %w[both one],
    'does_not_contain' => %w[other empty absent null scalar],
    'is_present' => %w[both one other],
    'is_not_present' => %w[empty absent null scalar]
  }.each do |operator, expected|
    context "when #{operator}" do
      let(:operator) { operator }

      it 'executes SQL with the expected option and missing-value semantics' do
        samples.each do |name, value|
          create(:contact, :with_email, account: account, identifier: name, custom_attributes: { choices: value })
        end
        create(:contact, :with_email, account: account, identifier: 'absent')
        create(:contact, identifier: 'foreign', custom_attributes: { choices: %w[VIP Regular] })
        result = described_class.new(account, user, { payload: [condition] }.with_indifferent_access).perform
        expect(result[:contacts].pluck(:identifier)).to match_array(expected)
      end
    end
  end

  { 'text' => %w[excluded other], 'number' => [12, 15], 'date' => %w[2026-12-01 2026-12-02],
    'checkbox' => [true, false] }.each do |type, (excluded, other)|
    context "with compound #{type} inequality" do
      let(:operator) { 'not_equal_to' }
      let(:excluded) { excluded }
      let(:other) { other }

      it 'groups absent values with inequality before applying AND' do
        create(:custom_attribute_definition, account: account, attribute_model: 'contact_attribute', attribute_key: 'scalar',
                                             attribute_display_type: type)
        wanted = create(:contact, :with_email, account: account, name: 'Wanted', custom_attributes: { scalar: other })
        missing = create(:contact, :with_email, account: account, name: 'Wanted')
        create(:contact, :with_email, account: account, name: 'Excluded', custom_attributes: { scalar: other })
        create(:contact, :with_email, account: account, name: 'Excluded')
        create(:contact, :with_email, account: account, name: 'Wanted', custom_attributes: { scalar: excluded })
        first = condition.merge(attribute_key: 'scalar', values: [excluded], query_operator: 'AND')
        second = { attribute_key: 'name', filter_operator: 'equal_to', values: ['Wanted'], query_operator: nil }
        result = described_class.new(account, user, { payload: [first, second] }.with_indifferent_access).perform
        expect(result[:contacts].ids).to contain_exactly(wanted.id, missing.id)
      end

      it 'supports inequality as the final condition after OR' do
        create(:custom_attribute_definition, account: account, attribute_model: 'contact_attribute', attribute_key: 'scalar',
                                             attribute_display_type: type)
        named = create(:contact, :with_email, account: account, name: 'Wanted', custom_attributes: { scalar: excluded })
        missing = create(:contact, :with_email, account: account, name: 'Other')
        create(:contact, :with_email, account: account, name: 'Other', custom_attributes: { scalar: excluded })
        first = { attribute_key: 'name', filter_operator: 'equal_to', values: ['Wanted'], query_operator: 'OR' }
        last = condition.merge(attribute_key: 'scalar', values: [excluded])
        result = described_class.new(account, user, { payload: [first, last] }.with_indifferent_access).perform
        expect(result[:contacts].ids).to contain_exactly(named.id, missing.id)
      end
    end
  end
end
