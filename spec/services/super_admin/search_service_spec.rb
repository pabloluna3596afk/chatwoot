require 'rails_helper'

RSpec.describe SuperAdmin::SearchService do
  let!(:account) { create(:account, name: 'Example_100%') }
  let!(:user) { create(:user, name: 'Support Agent', email: 'support@example.com') }

  it 'finds accounts by name with literal wildcard characters' do
    create(:account, name: 'ExampleX1000')

    result = described_class.new(params: { q: ' _100% ' }, search_type: 'Account').perform

    expect(result[:accounts]).to contain_exactly(account)
  end

  it 'finds users by email and by name' do
    %w[SUPPORT@EXAMPLE.COM agent].each do |query|
      result = described_class.new(params: { q: query }, search_type: 'User').perform
      expect(result[:users]).to contain_exactly(user)
    end
  end

  it 'matches numeric IDs exactly and returns no records for an out-of-range ID' do
    result = described_class.new(params: { q: account.id.to_s }, search_type: 'Account').perform
    expect(result[:accounts]).to contain_exactly(account)

    result = described_class.new(params: { q: '9' * 200 }, search_type: 'Account').perform
    expect(result[:accounts]).to be_empty
  end

  it 'returns no records for an empty query' do
    %w[Account User].each do |type|
      result = described_class.new(params: { q: '  ' }, search_type: type).perform
      expect(result.values.flatten).to be_empty
    end
  end

  it 'limits matches to one more than the displayed results, ordered by newest first' do
    accounts = create_list(:account, 8, name: 'Matching account')

    result = described_class.new(params: { q: 'Matching' }, search_type: 'Account').perform

    expect(result[:accounts].map(&:id)).to eq(accounts.last(6).reverse.map(&:id))
  end
end
