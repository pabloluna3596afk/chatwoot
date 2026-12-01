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

  %w[/payphone/response /payphone/response/ /payphone/response.json /payphone/response.json/ /payphone//response///].each do |path|
    it "removes sensitive data from return error and transaction events for #{path}" do
      route = Rails.application.routes.recognize_path(path, method: :get)
      expect(route).to include(controller: 'payphone/responses', action: 'show')

      [error_event, transaction_event].each do |event|
        event.rack_env = Rack::MockRequest.env_for("https://example.test#{path}?ctoken=test-secret",
                                                   'HTTP_REFERER' => 'https://example.test/?ctoken=test-secret',
                                                   'HTTP_COOKIE' => 'ctoken=test-secret', :input => 'test-secret')
        event.breadcrumbs = Sentry::BreadcrumbBuffer.new
        event.breadcrumbs.record(Sentry::Breadcrumb.new(message: 'test-secret'))
        expect(event.to_hash.to_json).to include('test-secret')
        described_class.filter(event)
        expect(event.request.to_hash).to include(url: "https://example.test#{path}", query_string: nil, data: nil,
                                                 headers: {}, cookies: {}, env: {})
        expect(event.to_hash.to_json).not_to include('test-secret')
        expect(event.breadcrumbs).to be_nil
      end
    end
  end

  %w[/app/accounts/1 /other/payphone/response /payphone/response-extra /payphone/response/other /payphone/response.json.extra].each do |path|
    it "preserves error and transaction telemetry for #{path}" do
      [error_event, transaction_event].each do |event|
        event.rack_env = Rack::MockRequest.env_for("https://example.test#{path}?test=kept", 'HTTP_REFERER' => 'https://example.test/kept')
        event.breadcrumbs = Sentry::BreadcrumbBuffer.new
        event.breadcrumbs.record(Sentry::Breadcrumb.new(message: 'kept'))
        original = event.to_hash
        expect(described_class.filter(event)).to equal(event)
        expect(event.to_hash).to eq(original)
      end
    end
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
