require 'rails_helper'

RSpec.describe 'captain:provision_default_assistants', type: :task do
  let(:task) { Rake::Task['captain:provision_default_assistants'] }
  let(:account) { create(:account) }

  before do
    account.update!(settings: {})
    account.enable_features!('captain_integration')
    task.reenable
  end

  it 'defaults to a read-only preview and reports counts' do
    original_settings = account.reload.settings.deep_dup
    expect do
      with_modified_env('DRY_RUN' => nil, 'ACCOUNT_IDS' => account.id.to_s) { task.invoke }
    end.to output(/total=1 counts=\{"created":1\} dry_run=true/).to_stdout
    expect(account.captain_assistants).to be_empty
    expect(account.reload.settings).to eq(original_settings)
  end

  it 'executes only the requested accounts and is idempotent even after deletion' do
    other = create(:account)
    other.update!(settings: {})
    other.enable_features!('captain_integration')
    with_modified_env('DRY_RUN' => 'false', 'ACCOUNT_IDS' => account.id.to_s) { task.invoke }
    expect(account.captain_assistants.count).to eq(1)
    expect(other.captain_assistants).to be_empty
    account.captain_assistants.sole.destroy!
    task.reenable
    expect do
      with_modified_env('DRY_RUN' => 'false', 'ACCOUNT_IDS' => account.id.to_s) { task.invoke }
    end.to output(/"completed":1/).to_stdout
    expect(account.captain_assistants).to be_empty
  end

  [nil, '', '0', '-1', '1,', '1 OR 1=1', '1.0'].each do |ids|
    it "rejects unsafe execution scope #{ids.inspect} before writing" do
      expect do
        with_modified_env('DRY_RUN' => 'false', 'ACCOUNT_IDS' => ids) { task.invoke }
      end.to raise_error(ArgumentError)
      expect(account.captain_assistants).to be_empty
    end
  end

  it 'rejects unknown ids and misspelled dry-run modes before writing' do
    expect do
      with_modified_env('DRY_RUN' => 'false', 'ACCOUNT_IDS' => "#{account.id},#{Account.maximum(:id) + 1}") { task.invoke }
    end.to raise_error(ArgumentError, 'ACCOUNT_IDS contains unknown accounts')
    task.reenable
    expect do
      with_modified_env('DRY_RUN' => 'FALSE', 'ACCOUNT_IDS' => account.id.to_s) { task.invoke }
    end.to raise_error(ArgumentError, 'DRY_RUN must be true or false')
    expect(account.captain_assistants).to be_empty
  end
end
