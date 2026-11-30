# CI runs the main suite without Active Record encryption keys, and the MCP model refuses to save credentials then.
# These specs run with test keys in the environment; a spec that removes a key still sees the missing-key behavior.
# The model may load while these keys are set, so Active Record encryption gets the same keys and then works if it does.
MCP_SPEC_ENCRYPTION_KEYS = { 'ACTIVE_RECORD_ENCRYPTION_PRIMARY_KEY' => 'test_primary_key_for_mcp_specs',
                             'ACTIVE_RECORD_ENCRYPTION_DETERMINISTIC_KEY' => 'test_deterministic_key_for_mcp_specs',
                             'ACTIVE_RECORD_ENCRYPTION_KEY_DERIVATION_SALT' => 'test_key_derivation_salt_for_mcp_specs' }.freeze

if ENV['ACTIVE_RECORD_ENCRYPTION_PRIMARY_KEY'].blank?
  ActiveRecord::Encryption.configure(primary_key: MCP_SPEC_ENCRYPTION_KEYS['ACTIVE_RECORD_ENCRYPTION_PRIMARY_KEY'],
                                     deterministic_key: MCP_SPEC_ENCRYPTION_KEYS['ACTIVE_RECORD_ENCRYPTION_DETERMINISTIC_KEY'],
                                     key_derivation_salt: MCP_SPEC_ENCRYPTION_KEYS['ACTIVE_RECORD_ENCRYPTION_KEY_DERIVATION_SALT'])
end

RSpec.configure do |config|
  config.define_derived_metadata(file_path: %r{/mcp}) { |metadata| metadata[:mcp_credentials] = true }
  config.around(:each, :mcp_credentials) do |example|
    ClimateControl.modify(MCP_SPEC_ENCRYPTION_KEYS.reject { |name, _| ENV[name].present? }) { example.run }
  end
end
