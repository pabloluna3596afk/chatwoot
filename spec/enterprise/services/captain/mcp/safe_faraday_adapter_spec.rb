require 'rails_helper'

RSpec.describe Captain::Mcp::SafeFaradayAdapter do
  let(:adapter) { described_class.new }

  # Calls ssrf_filter's private address check, so a gem update that renames it fails here
  describe '#net_http_connection' do
    it 'connects to the checked public address of the host' do
      allow(Resolv).to receive(:getaddresses).with('mcp.example.com').and_return(['93.184.216.34'])

      http = adapter.net_http_connection(url: URI('https://mcp.example.com/mcp'))

      expect(http.address).to eq('mcp.example.com')
      expect(http.ipaddr).to eq('93.184.216.34')
    end

    it 'raises UnsafeUrlError when the host resolves only to private addresses' do
      allow(Resolv).to receive(:getaddresses).with('internal.example.com').and_return(['10.0.0.5'])

      expect { adapter.net_http_connection(url: URI('https://internal.example.com/mcp')) }.to raise_error do |error|
        expect(error.class.name).to eq('SafeFetch::UnsafeUrlError')
      end
    end
  end

  context 'with a real local HTTP server' do
    let(:socket) { TCPServer.new('127.0.0.1', 0) }
    let(:delay) { 0 }
    let(:client) do
      Faraday.new("http://mcp.test:#{socket.addr[1]}") do |config|
        config.options.timeout = 0.1
        config.adapter described_class
      end
    end

    around do |example|
      WebMock.allow_net_connect!
      thread = Thread.new do
        connection = socket.accept
        connection.gets
        while (header = connection.gets) && header != "\r\n"
          next
        end
        sleep delay
        connection.write("HTTP/1.1 200 OK\r\nContent-Length: 2\r\nConnection: close\r\n\r\nok")
        connection.close
      end
      example.run
    ensure
      thread&.kill
      thread&.join
      socket.close
      WebMock.disable_net_connect!(allow_localhost: true)
    end

    before do
      allow(SsrfFilter::DEFAULT_RESOLVER).to receive(:call).with('mcp.test').and_return([IPAddr.new('127.0.0.1')])
    end

    it 'rejects a private DNS answer unless the installation explicitly allows it' do
      with_modified_env SAFE_FETCH_ALLOW_PRIVATE_NETWORK: 'false' do
        expect { client.get('/') }.to raise_error do |error|
          expect(error.class.name).to eq('SafeFetch::UnsafeUrlError')
        end
      end
    end

    it 'connects to the checked address once, preserving the original hostname' do
      with_modified_env SAFE_FETCH_ALLOW_PRIVATE_NETWORK: 'true' do
        expect(client.get('/').body).to eq('ok')
        expect(SsrfFilter::DEFAULT_RESOLVER).to have_received(:call).with('mcp.test').once
      end
    end

    context 'when the server stalls' do
      let(:delay) { 1 }

      it 'bounds the network read' do
        with_modified_env SAFE_FETCH_ALLOW_PRIVATE_NETWORK: 'true' do
          expect { client.get('/') }.to raise_error(Faraday::TimeoutError)
        end
      end
    end
  end
end
