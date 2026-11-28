require 'rails_helper'

RSpec.describe 'whatsapp:enable_quick_setup', type: :task do
  let(:task) { Rake::Task['whatsapp:enable_quick_setup'] }
  let(:feature) { 'whatsapp_embedded_signup_inbox_creation' }
  let!(:account) { create(:account) }
  let!(:defaults) do
    InstallationConfig.find_or_initialize_by(name: 'ACCOUNT_LEVEL_FEATURE_DEFAULTS').tap do |config|
      features = Featurable::FEATURE_LIST.deep_dup
      features.find { |item| item['name'] == feature }['enabled'] = false
      config.update!(value: features, locked: true)
    end
  end

  before do
    account.disable_features!(feature)
    task.reenable
  end

  it 'previews accounts and the persisted default without writing by default' do
    original_flags = account.attributes.slice('feature_flags', 'feature_flags_ext_1')
    original_defaults = defaults.value.deep_dup

    expect { with_modified_env('DRY_RUN' => nil) { task.invoke } }
      .to output(/DRY_RUN=true account=#{account.id}/).to_stdout

    expect(account.reload.attributes.slice('feature_flags', 'feature_flags_ext_1')).to eq(original_flags)
    expect(defaults.reload.value).to eq(original_defaults)
  end

  it 'enables only quick setup, preserves metadata and is repeatable' do
    account.update!(internal_attributes: { 'whatsapp_use_case' => 'Support' })
    original_flags = account.attributes.slice('feature_flags', 'feature_flags_ext_1')
    original_defaults = defaults.value.deep_dup

    with_modified_env('DRY_RUN' => 'false') { task.invoke }

    expect(account.reload).to be_feature_enabled(feature)
    expect(account.feature_flags).to eq(original_flags['feature_flags'])
    expect(account.feature_flags_ext_1).to eq(original_flags['feature_flags_ext_1'] | 16)
    expect(account.internal_attributes).to eq('whatsapp_use_case' => 'Support')
    original_defaults.find { |item| item['name'] == feature }['enabled'] = true
    expect(defaults.reload.value).to eq(original_defaults)

    task.reenable
    expect { with_modified_env('DRY_RUN' => 'false') { task.invoke } }
      .not_to output(/account=#{account.id}/).to_stdout
  end

  it 'keeps explicit preview mode read only' do
    with_modified_env('DRY_RUN' => 'true') { task.invoke }

    expect(account.reload).not_to be_feature_enabled(feature)
    expect(defaults.reload.value.find { |item| item['name'] == feature }['enabled']).to be(false)
  end
end
