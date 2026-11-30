require 'rails_helper'

RSpec.describe Migration::CopyCopilotWorkflowPreferencesJob do
  let(:account) { create(:account) }
  let(:originals) do
    { 'captain_models' => { 'copilot' => 'gpt-5-mini', 'assistant' => 'gpt-5.2' },
      'captain_features' => { 'copilot' => false, 'editor' => true }, 'unrelated' => 'preserve' }
  end

  before { account.update_column(:settings, originals) } # rubocop:disable Rails/SkipsModelValidations

  it 'backs up originals before adding both destinations and preserves every legacy value' do
    described_class.perform_now
    settings = account.reload.settings
    expect(settings['captain_models']).to eq(originals['captain_models'].merge('copilot_workflows' => 'gpt-5-mini'))
    expect(settings['captain_features']).to eq(originals['captain_features'].merge('copilot_workflows' => false))
    expect(settings[described_class::BACKUP_KEY]['originals']).to eq(originals.slice('captain_models', 'captain_features'))
    expect(settings['unrelated']).to eq('preserve')
  end

  it 'is idempotent and does not overwrite the backup or a later edit' do
    described_class.perform_now
    saved = account.reload.settings.deep_dup
    saved['captain_models']['copilot_workflows'] = 'gpt-5.2'
    account.update_column(:settings, saved) # rubocop:disable Rails/SkipsModelValidations
    described_class.perform_now
    expect(account.reload.settings).to eq(saved)
  end

  it 'lets existing destinations prevail including false and null values' do
    originals['captain_models']['copilot_workflows'] = nil
    originals['captain_features']['copilot_workflows'] = true
    account.update_column(:settings, originals) # rubocop:disable Rails/SkipsModelValidations
    described_class.perform_now
    expect(account.reload.settings).to eq(originals)
  end

  it 'lists per-account conflicts before copying without writing anything' do
    originals['captain_models']['copilot_workflows'] = 'gpt-5.2'
    account.update_column(:settings, originals) # rubocop:disable Rails/SkipsModelValidations
    output = StringIO.new
    described_class.inventory(output: output)
    entry = output.string.lines.map { |line| JSON.parse(line) }.find { |row| row['account_id'] == account.id }
    expect(entry['conflicts']).to eq(['captain_models'])
    expect(entry['preferences']['captain_models']['copilot_workflows']).to eq('gpt-5.2')
    expect(account.reload.settings).to eq(originals)
  end

  it 'restores only copied destinations and preserves later edits to either key or other features' do
    described_class.perform_now
    saved = account.reload.settings
    saved['captain_models'].merge!('copilot_workflows' => 'gpt-5.2', 'copilot' => 'gpt-5.1')
    saved['unrelated'] = 'edited'
    account.update_column(:settings, saved) # rubocop:disable Rails/SkipsModelValidations
    described_class.restore(account.id)
    settings = account.reload.settings
    expect(settings['captain_models']).to eq('copilot' => 'gpt-5.1', 'copilot_workflows' => 'gpt-5.2', 'assistant' => 'gpt-5.2')
    expect(settings['captain_features']).to eq(originals['captain_features'])
    expect(settings['unrelated']).to eq('edited')
    described_class.restore(account.id)
    expect(account.reload.settings).to eq(settings)
  end

  it 'does not restore preferences an administrator cleared after the copy' do
    described_class.perform_now
    saved = account.reload.settings
    saved['captain_models'] = nil
    account.update_column(:settings, saved) # rubocop:disable Rails/SkipsModelValidations
    described_class.restore(account.id)
    expect(account.reload.captain_models).to be_nil
  end

  it 'keeps invalid historical values intact without normalizing or changing other accounts' do
    originals['captain_models']['copilot'] = 'historical-private-model'
    account.update_column(:settings, originals) # rubocop:disable Rails/SkipsModelValidations
    other = create(:account)
    other_settings = other.settings.deep_dup
    described_class.perform_now
    expect(account.reload.captain_models.values_at('copilot', 'copilot_workflows')).to eq(['historical-private-model'] * 2)
    expect(other.reload.settings).to eq(other_settings)
  end

  it 'preserves the configured endpoint and account model routing' do
    endpoint = InstallationConfig.find_or_initialize_by(name: 'CAPTAIN_OPEN_AI_ENDPOINT')
    endpoint.update!(value: 'https://self-hosted.example.test/v1')
    previous = Llm::FeatureRouter.resolve(feature: 'copilot_workflows', account: account)
    described_class.perform_now
    expect(Llm::FeatureRouter.resolve(feature: 'copilot_workflows', account: account.reload)).to eq(previous)
    expect(Llm::FeatureRouter.resolve(feature: 'copilot', account: account)[:model]).to eq('gpt-5-mini')
    expect(endpoint.reload.value).to eq('https://self-hosted.example.test/v1')
  end

  it 'never changes a destination that existed before the copy when restoring' do
    originals['captain_models']['copilot_workflows'] = 'gpt-5.2'
    account.update_column(:settings, originals) # rubocop:disable Rails/SkipsModelValidations
    described_class.perform_now
    described_class.restore(account.id)
    expect(account.reload.captain_models).to eq(originals['captain_models'])
  end
end
