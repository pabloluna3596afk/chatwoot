# Copies preferences without running Account normalizers, which can remove historical values.
class Migration::CopyCopilotWorkflowPreferencesJob < ApplicationJob
  queue_as :async_database_migration

  BACKUP_KEY = 'copilot_workflows_preference_backup_v1'.freeze
  PREFERENCE_KEYS = %w[captain_models captain_features].freeze
  SOURCE = 'copilot'.freeze
  DESTINATION = 'copilot_workflows'.freeze

  def perform
    Account.find_each { |account| copy_preferences(account) }
  end

  def self.inventory(output: $stdout)
    Account.find_each do |account|
      preferences = PREFERENCE_KEYS.index_with { |key| account.settings[key]&.slice(SOURCE, DESTINATION) }
      next if preferences.values.all?(&:blank?)

      output.puts({ account_id: account.id, preferences: preferences, conflicts: conflicts(preferences),
                    backed_up: account.settings.key?(BACKUP_KEY) }.to_json)
    end
  end

  # Restore only destinations this job added and only while their values still match the copied ones.
  # Legacy aliases and unrelated preferences are never written by restore.
  def self.restore(account_id)
    account = Account.find(account_id)
    account.with_lock do
      settings = account.settings.deep_dup
      backup = settings[BACKUP_KEY]
      return unless backup && !backup.key?('restored_at')

      backup.fetch('copied').each do |key, value|
        preferences = settings[key]
        preferences.delete(DESTINATION) if preferences&.key?(DESTINATION) && preferences[DESTINATION] == value
      end
      backup['restored_at'] = Time.current.iso8601
      account.update_column(:settings, settings) # rubocop:disable Rails/SkipsModelValidations
    end
  end

  def self.conflicts(preferences)
    preferences.filter_map do |key, values|
      next unless values

      key if values.key?(SOURCE) && values.key?(DESTINATION) && values[SOURCE] != values[DESTINATION]
    end
  end
  private_class_method :conflicts

  private

  def missing_destinations(originals)
    originals.filter_map do |key, values|
      [key, values[SOURCE]] if values&.key?(SOURCE) && !values.key?(DESTINATION)
    end.to_h
  end

  def copy_preferences(account)
    account.with_lock do
      settings = account.settings.deep_dup
      return if settings.key?(BACKUP_KEY)

      originals = PREFERENCE_KEYS.index_with { |key| settings[key].deep_dup }
      copied = missing_destinations(originals)
      return if copied.empty?

      copied.each { |key, value| settings.fetch(key)[DESTINATION] = value }
      settings[BACKUP_KEY] = { 'originals' => originals, 'copied' => copied, 'copied_at' => Time.current.iso8601 }
      account.update_column(:settings, settings) # rubocop:disable Rails/SkipsModelValidations
    end
  end
end
