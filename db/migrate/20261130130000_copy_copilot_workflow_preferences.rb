class CopyCopilotWorkflowPreferences < ActiveRecord::Migration[8.0]
  def up
    Migration::CopyCopilotWorkflowPreferencesJob.perform_now
  end

  def down
    raise ActiveRecord::IrreversibleMigration,
          'Keep backups and legacy aliases. Restore individual accounts with Migration::CopyCopilotWorkflowPreferencesJob.restore after review.'
  end
end
