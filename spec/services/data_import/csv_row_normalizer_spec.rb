require 'rails_helper'

RSpec.describe DataImport::CsvRowNormalizer do
  it 'preserves exact custom keys before interpreting document-number aliases' do
    row = CSV.parse("Nivel-VIP,nivel_vip,ruc,RUC,Email\nA,B,C,D,a@example.com\n", headers: true).first
    result = described_class.normalize(row, custom_keys: %w[Nivel-VIP nivel_vip ruc])
    expect(result).to eq('Nivel-VIP' => 'A', 'nivel_vip' => 'B', 'ruc' => 'C', 'document_number' => 'D', 'email' => 'a@example.com')
  end

  it 'rejects duplicate columns before CSV::Row#to_h can overwrite them' do
    row = CSV.parse("email,email\na@example.com,b@example.com\n", headers: true).first
    expect { described_class.normalize(row) }.to raise_error(ActionController::ParameterMissing, /email/)
  end

  it 'rejects alias collisions instead of silently choosing the last column' do
    row = CSV.parse("document_number,RUC\nA,B\n", headers: true).first
    expect { described_class.normalize(row) }.to raise_error(ActionController::ParameterMissing, /document_number/)
  end

  it 'preserves undefined keys and removes only the file BOM' do
    expect(described_class.normalize({ "\uFEFFEmail" => 'a@example.com', 'Mi.Clave-VIP' => 'x' }))
      .to eq('email' => 'a@example.com', 'Mi.Clave-VIP' => 'x')
  end

  it 'rejects a definition sharing an import column rather than writing to the wrong field' do
    expect { described_class.normalize({ 'document_number' => 'custom' }, custom_keys: ['document_number']) }
      .to raise_error(ActionController::ParameterMissing, /document_number/)
  end
end
