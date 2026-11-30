# CI runs the main suite without Active Record encryption keys. The MCP model refuses to save credentials then, so
# these specs declare encryption as configured; the tests never read the stored ciphertext.
RSpec.configure do |config|
  config.define_derived_metadata(file_path: %r{/mcp}) { |metadata| metadata[:mcp_credentials] = true }
  config.before(:each, :mcp_credentials) { allow(Chatwoot).to receive(:encryption_configured?).and_return(true) }
end
