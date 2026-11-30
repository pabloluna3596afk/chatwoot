# CI runs the main suite without Active Record encryption keys, and the MCP model refuses to save credentials then.
# These specs run with test keys in the environment; a spec that removes a key still sees the missing-key behavior.
# The model class loads before this runs, so values are stored unencrypted, which is fine because specs never read ciphertext.
RSpec.configure do |config|
  config.define_derived_metadata(file_path: %r{/mcp}) { |metadata| metadata[:mcp_credentials] = true }
  config.around(:each, :mcp_credentials) do |example|
    keys = { 'ACTIVE_RECORD_ENCRYPTION_PRIMARY_KEY' => 'test_primary_key', 'ACTIVE_RECORD_ENCRYPTION_DETERMINISTIC_KEY' => 'test_deterministic_key',
             'ACTIVE_RECORD_ENCRYPTION_KEY_DERIVATION_SALT' => 'test_key_derivation_salt' }
    ClimateControl.modify(keys.reject { |name, _| ENV[name].present? }) { example.run }
  end
end
