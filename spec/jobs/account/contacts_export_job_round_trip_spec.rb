require 'rails_helper'

RSpec.describe Account::ContactsExportJob do
  let(:account) { create(:account) }
  let(:user) { create(:user, account: account, role: :administrator) }
  let(:values) do
    { 'Nivel-VIP' => 'Premium', 'nivel_vip' => 'Regular', 'ruc' => 'custom', 'opciones' => ['a"b', 'c,d'], 'amount' => -12.5, 'flag' => false }
  end

  it 'exports and reimports exact keys and typed values without overwriting document numbers' do
    values.each_key do |key|
      type = { 'opciones' => 'multi_list', 'amount' => 'number', 'flag' => 'checkbox' }.fetch(key, 'text')
      create(:custom_attribute_definition, account: account, attribute_model: 'contact_attribute', attribute_key: key,
                                           attribute_display_type: type, attribute_values: ['a"b', 'c,d'])
    end
    contact = create(:contact, account: account, email: 'roundtrip@example.com', document_number: '12345', custom_attributes: values)
    described_class.perform_now(account.id, user.id, %w[email document_number] + values.keys, {})
    csv = account.reload.contacts_export.download
    contact.update!(custom_attributes: {})
    data_import = create(:data_import, account: account)
    data_import.import_file.attach(io: StringIO.new(csv), filename: 'roundtrip.csv')
    DataImportJob.perform_now(data_import)

    expect(data_import.reload.processed_records).to eq(1)
    expect(contact.reload.custom_attributes).to eq(values)
    expect(contact.document_number).to eq('12345')
  end

  it 'rejects a row with colliding standard aliases without updating the contact' do
    contact = create(:contact, account: account, email: 'existing@example.com', document_number: 'original')
    data_import = create(:data_import, account: account)
    data_import.import_file.attach(io: StringIO.new("email,document_number,RUC\nexisting@example.com,A,B\n"), filename: 'collision.csv')
    DataImportJob.perform_now(data_import)
    expect(data_import.reload.processed_records).to eq(0)
    expect(data_import.failed_records.download).to include('document_number')
    expect(contact.reload.document_number).to eq('original')
  end

  it 'rejects an ambiguous export column instead of returning a custom value under a standard header' do
    create(:custom_attribute_definition, account: account, attribute_model: 'contact_attribute', attribute_key: 'document_number')
    expect { described_class.perform_now(account.id, user.id, ['document_number'], {}) }
      .to raise_error(ActionController::ParameterMissing, /document_number/)
  end
end
