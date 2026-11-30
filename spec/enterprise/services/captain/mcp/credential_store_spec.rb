require 'rails_helper'

RSpec.describe Captain::Mcp::CredentialStore do
  let(:account) { create(:account) }
  let(:assistant) { create(:captain_assistant, account: account) }
  let(:server) do
    Captain::McpServer.create!(account: account, assistant: assistant, name: 'Example', url: 'https://mcp.example.com/mcp')
  end
  let(:store) { described_class.new(server) }

  it 'persists credentials encrypted and reads them in a new process context' do
    skip('Skipping since Active Record encryption is not configured in this environment') unless Chatwoot.encryption_configured?
    skip('MCP encryption was not initialized at boot') if Captain::McpServer.encrypted_attributes.blank?

    store.write('oauth', { 'access_token' => 'private-token' })
    expect(described_class.new(server).read('oauth')).to eq('access_token' => 'private-token')
    raw = Captain::McpServer.connection.select_value("SELECT oauth_credentials FROM captain_mcp_servers WHERE id = #{server.id}")
    expect(raw.to_s).not_to include('private-token')
    store.delete('oauth')
    expect(described_class.new(server).read('oauth')).to be_nil
  end

  it 'does not save a token if the encryption configuration is removed' do
    server
    with_modified_env ACTIVE_RECORD_ENCRYPTION_PRIMARY_KEY: nil do
      expect { store.write('oauth', { 'access_token' => 'private-token' }) }.to raise_error do |error|
        expect(error.class.name).to eq('ActiveRecord::Encryption::Errors::Configuration')
      end
    end
    expect(server.reload.oauth_credentials).to eq({})
  end

  it 'reloads credentials under the row lock rather than overwriting a concurrent update' do
    skip('Skipping since Active Record encryption is not configured in this environment') unless Chatwoot.encryption_configured?

    other = described_class.new(server)
    expect(other.read('first')).to be_nil
    store.write('first', 'one')
    other.synchronize('oauth') { other.write('second', 'two') }
    expect(server.reload.oauth_credentials).to eq('first' => 'one', 'second' => 'two')
  end
end
