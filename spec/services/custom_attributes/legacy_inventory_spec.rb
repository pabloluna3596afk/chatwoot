require 'rails_helper'

RSpec.describe CustomAttributes::LegacyInventory do
  it 'counts invalid defined values in the account without changing or exposing them' do
    account = create(:account)
    create(:custom_attribute_definition, account: account, attribute_model: 'contact_attribute', attribute_key: 'amount',
                                         attribute_display_type: 'number')
    invalid = create(:contact, account: account, custom_attributes: { amount: 'legacy-secret' })
    create(:contact, account: account, custom_attributes: { amount: 0 })
    create(:contact, account: account, custom_attributes: { amount: nil })
    create(:contact, account: account)
    create(:contact, custom_attributes: { amount: 'other account' })
    previous = invalid.reload.attributes

    report = described_class.new(account: account).perform
    expect(report.sole).to include(key: 'amount', stored_rows: 3, invalid_rows: 1)
    expect(report.to_json).not_to include('legacy-secret', 'other account')
    expect(invalid.reload.attributes).to eq(previous)
  end
end
