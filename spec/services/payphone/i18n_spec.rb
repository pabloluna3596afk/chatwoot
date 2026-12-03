require 'rails_helper'

RSpec.describe I18n do
  %i[en es].each do |locale|
    it "resolves payment errors and receipt variables in #{locale}" do
      expect(described_class.t('payphone.errors.disabled', locale: locale, raise: true)).not_to include('Translation missing')
      expect(described_class.t('payphone.receipt.subject', locale: locale, plan: 'DEMO', raise: true)).to include('DEMO')
      expect(described_class.t('payphone.receipt.amount', locale: locale, amount: '$10.00', raise: true)).to include('$10.00')
    end
  end

  it 'keeps English and Spanish configuration keys in parity' do
    english = described_class.t('super_admin.payphone', locale: :en).deep_stringify_keys
    spanish = described_class.t('super_admin.payphone', locale: :es).deep_stringify_keys
    key_tree = lambda do |translations|
      translations.transform_values do |value|
        value.is_a?(Hash) ? key_tree.call(value) : nil
      end
    end

    expect(key_tree.call(spanish)).to eq(key_tree.call(english))
  end
end
