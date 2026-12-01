require 'rails_helper'

RSpec.describe Captain::Copilot::Aggregation do
  let(:account) { create(:account) }
  let(:admin) { create(:user, :administrator, account: account) }
  let(:resource) { Captain::Copilot::Resources.build('contacts', account: account, user: admin) }
  let(:definition) do
    create(:custom_attribute_definition, account: account, attribute_model: :contact_attribute,
                                         attribute_key: 'importe.ñ', attribute_display_type: :number, ai_eligible: true)
  end
  let(:specification) { { measure: 'sum', attribute: { definition_id: definition.id } } }
  let(:aggregation) { described_class.new(resource, resource.scope, time_zone: 'UTC', date_field: 'created_at') }
  let(:result) do
    aggregation.with_attribute_timeout do
      aggregation.prepare_attribute_relation(resource.scope, specification)
      aggregation.calculate_attributes
    end
  end

  before { definition }

  it 'uses PostgreSQL numeric exactly and reports every coverage counter for legacy values' do
    # Legacy values intentionally bypass the write contract to verify safe analytics.
    # rubocop:disable Rails/SkipsModelValidations
    [0, 0.1, 0.2, nil, '', " \t", 'broken', false, {}, []].each do |value|
      create(:contact, :with_email, account: account).update_columns(custom_attributes: { definition.attribute_key => value })
    end
    # rubocop:enable Rails/SkipsModelValidations
    create(:contact, :with_email, account: account)
    create(:contact, :with_email, account: create(:account))
    # Unresolved visitors must not be counted, including when the caller links from another resource.
    create(:contact, account: account, name: nil, email: nil, phone_number: nil)
    expected = Contact.connection.select_value('SELECT (0::numeric + 0.1::numeric + 0.2::numeric)::text')

    expect(result).to include(value: expected, matched_rows: 11, present_rows: 7, valid_rows: 3, invalid_rows: 4, missing_rows: 4)
  end

  functions = { 'count' => 'COUNT', 'count_present' => 'COUNT', 'sum' => 'SUM', 'average' => 'AVG',
                'minimum' => 'MIN', 'maximum' => 'MAX' }.freeze
  functions.each do |measure, function|
    context "with #{measure}" do
      let(:specification) { { measure: measure, attribute: { definition_id: definition.id } } }

      it 'matches the PostgreSQL result without converting decimal output to float' do
        values = [0, 1.25, 2.75]
        values.each do |value|
          create(:contact, :with_email, account: account).update!(custom_attributes: { definition.attribute_key => value })
        end
        expected = Contact.connection.select_value("SELECT #{function}(n)#{'::text' unless function == 'COUNT'} " \
                                                   'FROM (VALUES (0::numeric), (1.25::numeric), (2.75::numeric)) AS values(n)')

        expect(result).to include(value: expected, matched_rows: 3, present_rows: 3, valid_rows: 3, invalid_rows: 0, missing_rows: 0)
      end
    end
  end

  context 'with boolean values' do
    let(:definition) do
      create(:custom_attribute_definition, account: account, attribute_model: :contact_attribute,
                                           attribute_display_type: :checkbox, ai_eligible: true)
    end
    let(:specification) { { measure: 'count_present', attribute: { definition_id: definition.id } } }

    it 'counts false as useful and excludes a present but invalid legacy string' do
      # Legacy values intentionally bypass the write contract to verify safe analytics.
      # rubocop:disable Rails/SkipsModelValidations
      [false, true, 'false', nil, ' '].each do |value|
        create(:contact, :with_email, account: account).update_columns(custom_attributes: { definition.attribute_key => value })
      end
      # rubocop:enable Rails/SkipsModelValidations
      expect(result).to include(value: 2, matched_rows: 5, present_rows: 3, valid_rows: 2, invalid_rows: 1, missing_rows: 2)
    end
  end

  %w[date datetime].each do |type|
    context "with #{type} values" do
      let(:definition) do
        create(:custom_attribute_definition, account: account, attribute_model: :contact_attribute,
                                             attribute_display_type: type, ai_eligible: true)
      end
      let(:specification) { { measure: 'count_present', attribute: { definition_id: definition.id } } }

      it 'never casts impossible civil dates or PostgreSQL-incompatible datetime offsets' do
        values = if type == 'date'
                   %w[2024-02-29 2026-02-29 0000-01-01 2026-13-01]
                 else
                   %w[2026-12-01T12:00:00-05:00 2026-12-01T12:00:00+23:00 2026-02-30T12:00:00Z 2026-12-01T24:00:00Z]
                 end
        # Legacy values intentionally bypass the write contract to verify safe analytics.
        # rubocop:disable Rails/SkipsModelValidations
        values.each do |value|
          create(:contact, :with_email, account: account).update_columns(custom_attributes: { definition.attribute_key => value })
        end
        # rubocop:enable Rails/SkipsModelValidations
        expect(result).to include(value: 1, matched_rows: 4, present_rows: 4, valid_rows: 1, invalid_rows: 3, missing_rows: 0)
        # Grouping exercises value_sql's actual cast, not only its validity predicate.
        specification[:group_by] = [{ definition_id: definition.id }]
        grouped = aggregation.with_attribute_timeout do
          aggregation.prepare_attribute_relation(resource.scope, specification)
          aggregation.calculate_attributes
        end
        expect(grouped[:groups]).to include(include(group: [nil], valid_rows: 0, invalid_rows: 3))
      end
    end
  end

  it 'excludes a +23:00 datetime dimension from a numeric sum without a PostgreSQL cast error' do
    dimension = create(:custom_attribute_definition, account: account, attribute_model: :contact_attribute,
                                                     attribute_display_type: :datetime, ai_eligible: true)
    specification[:group_by] = [{ definition_id: dimension.id }]
    attributes = { definition.attribute_key => 100, dimension.attribute_key => '2026-12-01T12:00:00+23:00' }
    # PostgreSQL rejects this offset even though legacy writers could store it.
    # rubocop:disable Rails/SkipsModelValidations
    create(:contact, :with_email, account: account).update_columns(custom_attributes: attributes)
    # rubocop:enable Rails/SkipsModelValidations

    expect(result).to include(matched_rows: 1, present_rows: 1, valid_rows: 0, invalid_rows: 1, missing_rows: 0)
    expect(result[:groups]).to contain_exactly(include(group: [nil], value: nil, valid_rows: 0, invalid_rows: 1))
    expect(result[:dimension_coverage]).to eq(
      [{ definition_id: dimension.id, present_rows: 1, valid_rows: 0, invalid_rows: 1, missing_rows: 0 }]
    )
  end

  it 'refuses foreign, revoked and non-scalar definitions' do
    definition.update!(ai_eligible: false)
    expect { result }.to raise_error(ActiveRecord::RecordNotFound)
    foreign = create(:custom_attribute_definition, ai_eligible: true)
    specification[:attribute][:definition_id] = foreign.id
    expect { result }.to raise_error(ActiveRecord::RecordNotFound)
    # Legacy eligibility predates validation and must still be rejected at query time.
    # rubocop:disable Rails/SkipsModelValidations
    definition.update_columns(ai_eligible: true, attribute_display_type: CustomAttributeDefinition.attribute_display_types.fetch('multi_list'))
    # rubocop:enable Rails/SkipsModelValidations
    specification[:attribute][:definition_id] = definition.id
    expect { result }.to raise_error(ActiveRecord::RecordNotFound)
  end

  it 'returns full zero coverage for an empty authorized selection' do
    expect(result).to include(value: nil, matched_rows: 0, present_rows: 0, valid_rows: 0, invalid_rows: 0, missing_rows: 0)
  end

  context 'with conversation permissions' do
    let(:admin) { create(:user, account: account, role: :agent) }
    let(:resource) { Captain::Copilot::Resources::Conversations.new(account: account, user: admin) }
    let(:inbox) { create(:inbox, account: account) }
    let(:definition) do
      create(:custom_attribute_definition, account: account, attribute_model: :conversation_attribute,
                                           attribute_display_type: :number, ai_eligible: true)
    end

    it 'does not grant team members access without inbox membership' do
      team = create(:team, account: account)
      create(:team_member, team: team, user: admin)
      create(:conversation, account: account, inbox: inbox, team: team)
        .update!(custom_attributes: { definition.attribute_key => 99 })
      expect(result).to include(value: nil, matched_rows: 0)
    end

    it 'applies the Enterprise partial role before aggregating and excludes other accounts' do
      create(:inbox_member, inbox: inbox, user: admin)
      role = create(:custom_role, account: account, permissions: ['conversation_participating_manage'])
      AccountUser.find_by!(account: account, user: admin).update!(custom_role: role)
      mine = create(:conversation, account: account, inbox: inbox, assignee: admin)
      mine.update!(custom_attributes: { definition.attribute_key => 0.25 })
      create(:conversation, account: account, inbox: inbox, assignee: nil)
        .update!(custom_attributes: { definition.attribute_key => 100 })
      create(:conversation).update!(custom_attributes: { definition.attribute_key => 200 })
      expect(resource.scope.pluck(:id)).to eq([mine.id])
      expect(result).to include(value: '0.25', matched_rows: 1, valid_rows: 1)
    end

    it 'requires membership even if the user belongs to the inbox' do
      create(:inbox_member, inbox: inbox, user: admin)
      AccountUser.find_by!(account: account, user: admin).destroy!
      expect(resource.scope).to be_empty
      expect { result }.to raise_error(ArgumentError, /membership/)
    end
  end

  it 'validates predicate types, shape, reference shape, dimensions and limits before aggregation' do
    invalid = [
      { predicates: [{ definition_id: definition.id, operator: 'gt', value: '3' }] },
      { predicates: [{ definition_id: definition.id, operator: 'present', value: false }] },
      { predicates: [{ definition_id: definition.id, operator: 'eq' }] },
      { predicates: Array.new(21) { { definition_id: definition.id, operator: 'present' } } },
      { attribute: { definition_id: definition.id, sql: 'SELECT 1' } },
      { group_by: Array.new(3) { { definition_id: definition.id } } }
    ]
    invalid.each do |options|
      expect { aggregation.prepare_attribute_relation(resource.scope, specification.merge(options)) }.to raise_error(ArgumentError)
    end
  end

  it 'rejects datetime predicate offsets PostgreSQL cannot parse' do
    definition.update!(attribute_display_type: :datetime)
    specification[:predicates] = [{ definition_id: definition.id, operator: 'eq', value: '2026-12-01T12:00:00+23:00' }]
    expect { result }.to raise_error(ArgumentError, /offset/)
  end

  it 'separates units and includes coverage in every group and the total' do
    unit = create(:custom_attribute_definition, account: account, attribute_model: :contact_attribute,
                                              attribute_display_type: :text, ai_eligible: true)
    definition.update!(attribute_display_type: :currency, analytics_unit_attribute_id: unit.id)
    [['USD', 0.1], ['USD', 0.2], ['EUR', 9], [nil, 12]].each do |currency, value|
      attributes = { definition.attribute_key => value, unit.attribute_key => currency }
      create(:contact, :with_email, account: account).update!(custom_attributes: attributes)
    end
    expect(result).to include(matched_rows: 4, present_rows: 4, valid_rows: 3, invalid_rows: 1, missing_rows: 0,
                              unit_definition_id: unit.id)
    expect(result[:groups]).to contain_exactly(
      include(group: ['USD'], value: '0.3', matched_rows: 2, present_rows: 2, valid_rows: 2, invalid_rows: 0, missing_rows: 0),
      include(group: ['EUR'], value: '9', matched_rows: 1, present_rows: 1, valid_rows: 1, invalid_rows: 0, missing_rows: 0),
      include(group: [nil], value: nil, matched_rows: 1, present_rows: 1, valid_rows: 0, invalid_rows: 1, missing_rows: 0)
    )
    expect(result).not_to have_key(:value)
    unit.update!(ai_eligible: false)
    expect { aggregation.with_attribute_timeout { aggregation.prepare_attribute_relation(resource.scope, specification) } }
      .to raise_error(ActiveRecord::RecordNotFound)
  end

  context 'with a date dimension' do
    let(:dimension) do
      create(:custom_attribute_definition, account: account, attribute_model: :contact_attribute,
                                           attribute_display_type: :date, ai_eligible: true)
    end
    let(:specification) do
      { measure: 'sum', attribute: { definition_id: definition.id }, group_by: [{ definition_id: dimension.id }] }
    end

    before do
      values = ['2026-12-01', '2026-02-30', nil, ' ']
      # Invalid legacy dimensions must exclude their otherwise valid measure.
      # rubocop:disable Rails/SkipsModelValidations
      values.each do |value|
        attributes = { definition.attribute_key => 100, dimension.attribute_key => value }
        create(:contact, :with_email, account: account).update_columns(custom_attributes: attributes)
      end
      # rubocop:enable Rails/SkipsModelValidations
    end

    it 'reports independent dimension coverage and excludes invalid dimensions from measure coverage' do
      expect(result).to include(matched_rows: 4, present_rows: 4, valid_rows: 3, invalid_rows: 1, missing_rows: 0)
      expect(result[:dimension_coverage]).to eq(
        [{ definition_id: dimension.id, present_rows: 2, valid_rows: 1, invalid_rows: 1, missing_rows: 2 }]
      )
      expect(result[:groups]).to contain_exactly(
        include(group: [Date.new(2026, 12, 1)], value: '100', valid_rows: 1, invalid_rows: 0),
        include(group: [nil], value: '200', valid_rows: 2, invalid_rows: 1,
                dimension_coverage: [include(present_rows: 1, valid_rows: 0, invalid_rows: 1, missing_rows: 2)])
      )
    end

    it 'excludes invalid dimensions from count_present too' do
      specification[:measure] = 'count_present'
      expect(result[:groups].sum { |group| group[:value] }).to eq(3)
    end

    it 'excludes invalid dimensions from count while retaining the group without a dimension' do
      specification[:measure] = 'count'
      expect(result[:groups].sum { |group| group[:value] }).to eq(3)
    end
  end

  context 'with link attributes pending an exact SQL contract' do
    let(:definition) do
      create(:custom_attribute_definition, account: account, attribute_model: :contact_attribute,
                                           attribute_display_type: :link, ai_eligible: true)
    end

    it 'rejects link measures rather than counting malformed legacy URLs as valid' do
      expect { result }.to raise_error(ArgumentError, /Link analytics requires exact ValueContract/)
    end

    it 'rejects link dimensions and predicates through the same entry point' do
      measure = create(:custom_attribute_definition, account: account, attribute_model: :contact_attribute,
                                                    attribute_display_type: :number, ai_eligible: true)
      specification[:attribute] = { definition_id: measure.id }
      specification[:group_by] = [{ definition_id: definition.id }]
      expect { result }.to raise_error(ArgumentError, /Link analytics/)
      specification.delete(:group_by)
      specification[:predicates] = [{ definition_id: definition.id, operator: 'present' }]
      expect { result }.to raise_error(ArgumentError, /Link analytics/)
    end
  end

  it 'returns an error without partial totals above the group limit' do
    stub_const('Captain::Copilot::Aggregation::MAX_GROUPS', 1)
    [1, 2].each do |value|
      create(:contact, :with_email, account: account).update!(custom_attributes: { definition.attribute_key => value })
    end
    specification[:group_by] = [{ definition_id: definition.id }]
    expect { result }.to raise_error(ArgumentError, /No partial totals/)
  end

  it 'revalidates the account and model of a unit definition at query time' do
    unit = create(:custom_attribute_definition, account: account, attribute_model: :contact_attribute, ai_eligible: true)
    definition.update!(attribute_display_type: :currency, analytics_unit_attribute_id: unit.id)
    unit.update!(attribute_model: :conversation_attribute)
    expect { result }.to raise_error(ActiveRecord::RecordNotFound)
  end

  it 'requires approval when the bounded probe exceeds the row threshold' do
    stub_const('Captain::Copilot::Aggregation::Attributes::HEAVY_ROWS', 2)
    3.times { create(:contact, :with_email, account: account) }
    aggregation.prepare_attribute_relation(resource.scope, specification)
    aggregation.with_attribute_timeout { expect(aggregation.heavy_attributes?).to be(true) }
  end

  it 'probes at most 10001 candidates and never executes an aggregate for the estimate' do
    create(:contact, :with_email, account: account)
    aggregation.prepare_attribute_relation(resource.scope, specification)
    statements = []
    subscriber = ActiveSupport::Notifications.subscribe('sql.active_record') { |*, event| statements << event[:sql] }
    aggregation.with_attribute_timeout { expect(aggregation.heavy_attributes?).to be(false) }
    expect(statements.grep(/SELECT.*contacts.*LIMIT/i).join).to match(/10001|\$\d/)
    expect(statements.grep(/SUM\(|COUNT\(/i)).to be_empty
  ensure
    ActiveSupport::Notifications.unsubscribe(subscriber) if subscriber
  end

  it 'restores the previous timeout on success and after an actual PostgreSQL cancellation' do
    connection = Contact.connection
    previous = connection.select_value('SHOW statement_timeout')
    aggregation.with_attribute_timeout { expect(connection.select_value('SHOW statement_timeout')).not_to eq(previous) }
    expect(connection.select_value('SHOW statement_timeout')).to eq(previous)
    stub_const('Captain::Copilot::Aggregation::Attributes::TIMEOUT_SECONDS', 0.02)
    expect { aggregation.with_attribute_timeout { connection.execute('SELECT pg_sleep(0.1)') } }
      .to raise_error(ActiveRecord::StatementInvalid)
    expect(connection.select_value('SHOW statement_timeout')).to eq(previous)
  end
end
