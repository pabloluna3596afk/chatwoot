require 'rails_helper'
require 'socket'

RSpec.describe Captain::Tools::Copilot::SearchChatwootDocsService do
  let(:account) { create(:account, locale: 'en') }
  let(:assistant) { create(:captain_assistant, account: account) }
  let(:service) { described_class.new(assistant) }
  let(:portal) { 'https://guide.example.com/hc/help-center' }
  let(:configured_url) { portal }
  let(:query) { 'Configure notifications' }
  let(:article) { { title: 'Notifications', link: '/hc/help-center/articles/1-notifications' } }

  before do
    allow(GlobalConfig).to receive(:get_value).and_call_original
    allow(GlobalConfig).to receive(:get_value).with('COPILOT_PRODUCT_GUIDE_URL').and_return(configured_url)
    stub_request(:get, "#{portal}/en.json").to_return(body: { meta: { default_locale: 'en' } }.to_json)
    stub_request(:get, "#{portal}/en/articles.json").with(query: { query: query }).to_return(body: { payload: [article] }.to_json)
    stub_request(:get, "#{portal}/articles/1-notifications.md").to_return(body: 'Enable audio notifications in your profile.')
  end

  around do |example|
    with_modified_env COPILOT_PRODUCT_GUIDE_URL: nil do
      example.run
    end
  end

  it 'reads the configured portal and cites the article without customer data' do
    expect(service.execute(query: query)).to include('Title: Notifications', "URL: #{portal}/articles/1-notifications", 'Enable audio notifications')
    expect(a_request(:get, "#{portal}/en/articles.json").with(query: { query: query })).to have_been_made.once
  end

  it 'gives ENV precedence over installation settings, including an explicitly empty value' do
    with_modified_env COPILOT_PRODUCT_GUIDE_URL: '' do
      expect(service.active?).to be false
      expect(service.execute(query: query)).to eq('The product guide is not configured.')
    end
    with_modified_env COPILOT_PRODUCT_GUIDE_URL: "#{portal}/es_EC" do
      expect(described_class.new(assistant).send(:default_locale)).to eq('es_EC')
    end
  end

  context 'with a locale in the configured URL' do
    let(:configured_url) { "#{portal}/es_EC" }

    it 'searches both account and configured locales at the portal root' do
      stub_request(:get, "#{portal}/es_EC/articles.json").with(query: { query: query }).to_return(body: { payload: [] }.to_json)
      expect(service.execute(query: query)).to include('Enable audio notifications')
      expect(a_request(:get, "#{portal}/en.json")).not_to have_been_made
    end
  end

  context 'without configuration' do
    let(:configured_url) { '' }

    it 'does not register or request the guide' do
      expect(service.active?).to be false
      expect(a_request(:get, /guide.example.com/)).not_to have_been_made
    end
  end

  it 'rejects invalid configured URLs' do
    %w[ftp://guide.example.com/hc/help-center https://user:secret@guide.example.com/hc/help-center https://guide.example.com/elsewhere].each do |url|
      allow(GlobalConfig).to receive(:get_value).with('COPILOT_PRODUCT_GUIDE_URL').and_return(url)
      expect(described_class.new(assistant).active?).to be false
    end
  end

  it 'drops external, other-portal and encoded traversal links before fetching' do
    links = ['https://attacker.example/hc/help-center/articles/x', '//attacker.example/x', '/hc/other/articles/x',
             '/hc/help-center/articles/%2e%2e', '/hc/help-center/articles/%2fsecret', '/hc/help-center/articles/%5csecret']
    payload = links.map { |link| { title: 'Outside', link: link } } + [article]
    stub_request(:get, "#{portal}/en/articles.json").with(query: { query: query }).to_return(body: { payload: payload }.to_json)
    expect(service.execute(query: query)).to include('Enable audio notifications')
    expect(a_request(:get, /attacker|other|secret/)).not_to have_been_made
  end

  it 'does not follow article or search redirects' do
    stub_request(:get, "#{portal}/articles/1-notifications.md").to_return(status: 302, headers: { 'Location' => 'https://attacker.example/x' })
    expect(service.execute(query: query)).to eq(error: described_class::UNREACHABLE_MESSAGE)
    stub_request(:get, "#{portal}/en/articles.json").with(query: { query: query })
                                                    .to_return(status: 302, headers: { 'Location' => 'https://attacker.example/x' })
    expect(service.execute(query: query)).to eq(error: described_class::UNREACHABLE_MESSAGE)
    expect(a_request(:get, /attacker/)).not_to have_been_made
  end

  it 'returns an empty result without blocking the turn' do
    stub_request(:get, "#{portal}/en/articles.json").with(query: { query: query }).to_return(body: { payload: [] }.to_json)
    expect(service.execute(query: query)).to eq('The product docs returned no articles.')
  end

  it 'returns a tool error on network timeout or malformed JSON' do
    stub_request(:get, "#{portal}/en/articles.json").with(query: { query: query }).to_timeout
    expect(service.execute(query: query)).to eq(error: described_class::UNREACHABLE_MESSAGE)
    stub_request(:get, "#{portal}/en/articles.json").with(query: { query: query }).to_return(body: '<html>unavailable</html>')
    expect(service.execute(query: query)).to eq(error: described_class::UNREACHABLE_MESSAGE)
  end

  context 'with a real local fake HTTP server' do
    let(:socket) { TCPServer.new('127.0.0.1', 0) }
    let(:portal) { "http://127.0.0.1:#{socket.addr[1]}/hc/help-center" }
    let(:configured_url) { "#{portal}/en" }
    let(:requests) { Queue.new }
    let(:response_delay) { 0 }

    around do |example|
      WebMock.allow_net_connect!
      thread = Thread.new do
        loop do
          client = socket.accept
          request = client.gets
          while (header = client.gets) && header != "\r\n"
            next
          end
          requests << request
          sleep response_delay
          body = if request.include?('/articles.json')
                   { payload: [article] }.to_json
                 else
                   'Enable audio notifications in your profile.'
                 end
          client.write("HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: #{body.bytesize}\r\nConnection: close\r\n\r\n#{body}")
          client.close
        end
      end
      example.run
    ensure
      thread&.kill
      thread&.join
      socket.close
      WebMock.disable_net_connect!(allow_localhost: true)
    end

    before do
      WebMock.reset!
    end

    it 'fetches search JSON and article Markdown over HTTP' do
      expect(service.execute(query: query)).to include('Enable audio notifications')
      expect(requests.size).to eq(2)
    end

    context 'when the server stalls' do
      let(:response_delay) { 1 }

      it 'bounds the whole request and returns control to the turn' do
        stub_const("#{described_class}::SEARCH_TIMEOUT", 0.05)
        expect(service.execute(query: query)).to eq(error: described_class::UNREACHABLE_MESSAGE)
      end
    end
  end
end
