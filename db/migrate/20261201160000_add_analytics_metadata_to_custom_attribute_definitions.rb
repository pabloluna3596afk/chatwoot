class AddAnalyticsMetadataToCustomAttributeDefinitions < ActiveRecord::Migration[7.2]
  def change
    add_column :custom_attribute_definitions, :ai_eligible, :boolean, default: false, null: false
    add_column :custom_attribute_definitions, :analytics_unit, :string
    add_reference :custom_attribute_definitions, :analytics_unit_attribute, foreign_key: { to_table: :custom_attribute_definitions }
  end
end
