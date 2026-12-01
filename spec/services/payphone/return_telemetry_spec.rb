require 'rails_helper'
require 'sentry-ruby'

RSpec.describe Payphone::ReturnTelemetry do
  let(:configuration) { Sentry::Configuration.new.tap { |config| config.send_default_pii = true } }
  let(:error_event) { Sentry::ErrorEvent.new(configuration: configuration) }
  let(:transaction_event) do
    hub = Sentry::Hub.new(Sentry::Client.new(configuration), Sentry::Scope.new)
    transaction = Sentry::Transaction.new(hub: hub, name: 'payphone-return')
    Sentry::TransactionEvent.new(configuration: configuration, transaction: transaction)
  end

  it 'removes request queries, headers, bodies and breadcrumbs from return error and transaction events' do
    [error_event, transaction_event].each do |event|
      event.rack_env = Rack::MockRequest.env_for('https://example.test/payphone/response?ctoken=test-secret',
                                                 'HTTP_REFERER' => 'https://example.test/?ctoken=test-secret')
      expect(event.to_hash.to_json).to include('test-secret')
      described_class.filter(event)
      expect(event.request.url).to eq('https://example.test/payphone/response')
      expect(event.to_hash.to_json).not_to include('test-secret')
      expect(event.breadcrumbs).to be_nil
    end
  end

  it 'preserves telemetry for other requests' do
    error_event.rack_env = Rack::MockRequest.env_for('https://example.test/app/accounts/1?test=kept')
    expect(described_class.filter(error_event).request.query_string).to eq('test=kept')
  end

  it 'filters card secrets and holder data from nested Rails parameters and query strings' do
    filter = ActiveSupport::ParameterFilter.new(Rails.application.config.filter_parameters)
    params = { 'ctoken' => 'secret', 'cardToken' => 'secret', 'PAN' => 'secret', 'cvv' => 'secret',
               'holder_name' => 'secret', 'holder_document' => 'secret', 'holder_email' => 'secret', 'holder_phone' => 'secret',
               'order' => { 'cardHolder' => 'secret', 'card_number' => 'secret', 'cvc' => 'secret' } }
    expect(filter.filter(params).to_json).not_to include('secret')
    expect(filter.filter({ 'company_name' => 'Test Company' })).to eq('company_name' => 'Test Company')
    request = ActionDispatch::Request.new('QUERY_STRING' => 'ctoken=secret&cardToken=secret', 'action_dispatch.parameter_filter' =>
                                         Rails.application.config.filter_parameters)
    expect(request.filtered_path).not_to include('secret')
  end
end
