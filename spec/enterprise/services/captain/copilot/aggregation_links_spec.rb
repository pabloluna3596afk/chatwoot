require 'rails_helper'

RSpec.describe Captain::Copilot::Aggregation do
  let(:account) { create(:account) }
  let(:user) { create(:user, :administrator, account: account) }
  let(:resource) { Captain::Copilot::Resources.build('contacts', account: account, user: user) }
  let(:definition) do
    create(:custom_attribute_definition, account: account, attribute_model: :contact_attribute,
                                         attribute_display_type: :link, ai_eligible: true)
  end
  let(:specification) { { measure: 'count_present', attribute: { definition_id: definition.id } } }
  let(:aggregation) { described_class.new(resource, resource.scope, time_zone: 'UTC', date_field: 'created_at') }
  let(:connection) { Contact.connection }
  let(:valid_links) { ['https://[2001:db8::1]/path?q=one#fragment', 'http://example.com/?a=1&b=2#part'] }
  let(:legacy_values) { [*valid_links, 'http://[', 'https://example.com/a b', '', ' ', nil, false, 12, {}] }
  let(:result) do
    aggregation.with_attribute_timeout do
      aggregation.prepare_attribute_relation(resource.scope, specification)
      aggregation.calculate_attributes
    end
  end

  before do
    legacy_values.each do |value|
      contact = create(:contact, :with_email, account: account)
      # Deliberately persist legacy invalid JSON without changing the write contract.
      json = connection.quote({ definition.attribute_key => value }.to_json)
      connection.execute("UPDATE contacts SET custom_attributes = #{json}::jsonb WHERE id = #{contact.id}")
    end
  end

  it 'counts only exact ValueContract links and reports every coverage counter' do
    expect(result).to include(value: 2, matched_rows: 10, present_rows: 7, valid_rows: 2, invalid_rows: 5, missing_rows: 3)
    expect(result.to_json).not_to include(*valid_links, 'http://[')
  end

  it 'supports count and reports invalid legacy links independently' do
    specification[:measure] = 'count'
    expect(result).to include(value: 10, valid_rows: 2, invalid_rows: 5)
  end

  it 'groups valid IPv6, query and fragment strings and reports invalid dimension coverage' do
    specification[:group_by] = [{ definition_id: definition.id }]
    expect(result[:groups]).to contain_exactly(
      include(group: [valid_links.first], value: 1, valid_rows: 1),
      include(group: [valid_links.last], value: 1, valid_rows: 1),
      include(group: [nil], value: 0, present_rows: 5, valid_rows: 0, invalid_rows: 5, missing_rows: 3)
    )
    expect(result[:dimension_coverage]).to eq(
      [{ definition_id: definition.id, present_rows: 7, valid_rows: 2, invalid_rows: 5, missing_rows: 3 }]
    )
  end

  %w[eq not_eq].each do |operator|
    it "supports exact typed #{operator} predicates after materialization" do
      specification[:predicates] = [{ definition_id: definition.id, operator: operator, value: valid_links.first }]
      expect(result).to include(value: 1, matched_rows: 1, valid_rows: 1, invalid_rows: 0)
    end
  end

  %w[present missing].each do |operator|
    it "preserves useful-value #{operator} semantics for link predicates" do
      specification[:predicates] = [{ definition_id: definition.id, operator: operator }]
      expected = operator == 'present' ? { value: 2, matched_rows: 7 } : { value: 0, matched_rows: 3 }
      expect(result).to include(expected)
    end
  end

  ['http://[', 'https://example.com/a b'].each do |value|
    it "rejects invalid predicate #{value.inspect} before materialization" do
      specification[:predicates] = [{ definition_id: definition.id, operator: 'eq', value: value }]
      expect(CustomAttributes::ValueContract).not_to receive(:valid?).with(definition, valid_links.first)
      expect { result }.to raise_error(ArgumentError, /Invalid predicate/)
    end
  end

  it 'materializes a link used only as a predicate on a numeric measure' do
    numeric = create(:custom_attribute_definition,
                     account: account,
                     attribute_model: :contact_attribute,
                     attribute_display_type: :number,
                     ai_eligible: true)
    json = connection.quote({ numeric.attribute_key => 0.25 }.to_json)
    connection.execute("UPDATE contacts SET custom_attributes = custom_attributes || #{json}::jsonb WHERE account_id = #{account.id}")
    specification.merge!(measure: 'sum', attribute: { definition_id: numeric.id },
                         predicates: [{ definition_id: definition.id, operator: 'eq', value: valid_links.first }])
    expect(result).to include(value: '0.25', matched_rows: 1, valid_rows: 1)
  end

  it 'supports link unit dimensions without mixing or accepting invalid currencies' do
    numeric = create(:custom_attribute_definition,
                     account: account,
                     attribute_model: :contact_attribute,
                     attribute_display_type: :currency,
                     ai_eligible: true,
                     analytics_unit_attribute_id: definition.id)
    json = connection.quote({ numeric.attribute_key => 0.25 }.to_json)
    connection.execute("UPDATE contacts SET custom_attributes = custom_attributes || #{json}::jsonb WHERE account_id = #{account.id}")
    specification.merge!(measure: 'sum', attribute: { definition_id: numeric.id })
    expect(result).to include(matched_rows: 10, valid_rows: 2, invalid_rows: 8, unit_definition_id: definition.id)
    expect(result[:groups]).to contain_exactly(
      include(group: [valid_links.first], value: '0.25', valid_rows: 1),
      include(group: [valid_links.last], value: '0.25', valid_rows: 1),
      include(group: [nil], value: nil, valid_rows: 0, invalid_rows: 8)
    )
  end

  it 'materializes only the authorized filtered relation' do
    foreign = create(:contact, :with_email, account: create(:account))
    foreign.update!(custom_attributes: { definition.attribute_key => 'https://foreign.example/' })
    allowed = resource.scope.order(:id).first
    allow(CustomAttributes::ValueContract).to receive(:valid?).and_call_original
    expect(CustomAttributes::ValueContract).not_to receive(:valid?).with(definition, 'https://foreign.example/')
    aggregation.with_attribute_timeout do
      aggregation.prepare_attribute_relation(resource.scope.where(id: allowed.id), specification)
      expect(aggregation.calculate_attributes).to include(value: 1, matched_rows: 1)
    end
  end

  it 'supports repeated and nested queries on the same connection and removes all temporary tables' do
    aggregation.with_attribute_timeout do
      aggregation.prepare_attribute_relation(resource.scope, specification)
      2.times { expect(aggregation.calculate_attributes).to include(value: 2) }
      nested = described_class.new(resource, resource.scope, time_zone: 'UTC', date_field: 'created_at')
      nested.with_attribute_timeout do
        nested.prepare_attribute_relation(resource.scope, specification)
        expect(nested.calculate_attributes).to include(value: 2)
      end
    end
    tables = connection.select_values("SELECT relname FROM pg_class WHERE relnamespace = pg_my_temp_schema() AND relname LIKE 'copilot_links_%'")
    expect(tables).to be_empty
  end

  it 'rolls back temporary tables and restores timeout when Ruby validation exceeds the deadline' do
    previous = connection.select_value('SHOW statement_timeout')
    start = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    allow(Process).to receive(:clock_gettime).and_call_original
    allow(Process).to receive(:clock_gettime).with(Process::CLOCK_MONOTONIC).and_return(start)
    allow(CustomAttributes::ValueContract).to receive(:valid?).and_wrap_original do |original, *args|
      value = original.call(*args)
      allow(Process).to receive(:clock_gettime).with(Process::CLOCK_MONOTONIC).and_return(start + 6)
      value
    end
    expect { result }.to raise_error(ArgumentError, /five second deadline/)
    expect(connection.select_value('SHOW statement_timeout')).to eq(previous)
    tables = connection.select_values("SELECT relname FROM pg_class WHERE relnamespace = pg_my_temp_schema() AND relname LIKE 'copilot_links_%'")
    expect(tables).to be_empty
  end

  it 'rolls back the temporary table after a real PostgreSQL cancellation during materialization' do
    previous = connection.select_value('SHOW statement_timeout')
    allow(connection).to receive(:exec_query).and_wrap_original do |original, *args|
      if args.first.start_with?('INSERT INTO "copilot_links_')
        connection.execute('SET LOCAL statement_timeout = 1')
        connection.execute('SELECT pg_sleep(0.05)')
      end
      original.call(*args)
    end
    expect { result }.to raise_error(ActiveRecord::StatementInvalid)
    expect(connection.select_value('SHOW statement_timeout')).to eq(previous)
    tables = connection.select_values("SELECT relname FROM pg_class WHERE relnamespace = pg_my_temp_schema() AND relname LIKE 'copilot_links_%'")
    expect(tables).to be_empty
  end

  context 'with more than one batch' do
    let(:legacy_values) { [] }

    it 'validates 501 candidates in bounded batches of 500 without an unlimited IN clause' do
      json = connection.quote({ definition.attribute_key => valid_links.first }.to_json)
      connection.execute('INSERT INTO contacts (account_id, name, email, custom_attributes, created_at, updated_at) ' \
                         "SELECT #{account.id}, 'Batch', 'batch' || n || '@example.com', #{json}::jsonb, NOW(), NOW() " \
                         'FROM generate_series(1, 501) AS n')
      statements = []
      subscriber = ActiveSupport::Notifications.subscribe('sql.active_record') { |*, event| statements << event }
      expect(result).to include(value: 501, matched_rows: 501)
      inserts = statements.select { |event| event[:sql].include?('INSERT INTO "copilot_links_') }
      expect(inserts.size).to eq(2)
      expect(inserts.map { |event| event[:binds].size }).to eq([500, 1])
      sql = statements.map { |event| event[:sql] }
      expect(sql.grep(/IN \(/).all? { |statement| statement.scan(', ').size < 501 }).to be(true)
    ensure
      ActiveSupport::Notifications.unsubscribe(subscriber) if subscriber
    end
  end
end
