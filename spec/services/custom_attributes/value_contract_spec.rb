require 'rails_helper'

RSpec.describe CustomAttributes::ValueContract do
  it 'rejects non-finite numbers and non-numeric containers' do
    definition = build(:custom_attribute_definition, attribute_display_type: 'number')
    [Float::INFINITY, Float::NAN, BigDecimal('12.5'), '1', true, [], {}].each do |value|
      expect(described_class.valid?(definition, value)).to be(false)
    end
    [0, -1, 1.5, nil].each { |value| expect(described_class.valid?(definition, value)).to be(true) }
  end

  it 'requires ISO civil dates and timestamps with explicit offsets' do
    date = build(:custom_attribute_definition, attribute_display_type: 'date')
    datetime = build(:custom_attribute_definition, attribute_display_type: 'datetime')
    %w[01/12/2026 2026-02-30 2026-12-01T00:00:00Z].each { |value| expect(described_class.valid?(date, value)).to be(false) }
    %w[2026-02-30T00:00:00Z 2026-12-01T08:00:00 2026-12-01].each { |value| expect(described_class.valid?(datetime, value)).to be(false) }
    expect(described_class).to be_valid(datetime, '2026-12-01T08:00:00.123Z')
  end

  it 'requires option strings and rejects arrays containing unknown values or objects' do
    definition = build(:custom_attribute_definition, attribute_display_type: 'multi_list', attribute_values: %w[VIP Regular])
    [['unknown'], ['VIP', 1], [{ 'name' => 'VIP' }], 'VIP'].each do |value|
      expect(described_class.valid?(definition, value)).to be(false)
    end
    [[], ['VIP'], nil].each { |value| expect(described_class.valid?(definition, value)).to be(true) }
  end

  it 'rejects malformed HTTP hosts and spaces anywhere in a link' do
    definition = build(:custom_attribute_definition, attribute_display_type: 'link')
    ['http://[', 'https://example.com/a b'].each do |value|
      expect(described_class.valid?(definition, value)).to be(false)
    end
  end

  it 'accepts HTTP links with IPv6 hosts, queries and fragments' do
    definition = build(:custom_attribute_definition, attribute_display_type: 'link')
    %w[http://[::1]/path https://[2001:db8::1]:8443/a?x=1#fragment https://example.com/a?x=1#fragment].each do |value|
      expect(described_class.valid?(definition, value)).to be(true)
    end
  end
end
