# Read-only counts for defined attributes. Does not include values or rewrite data.
class CustomAttributes::LegacyInventory
  MODELS = { 'contact' => 'Contact', 'conversation' => 'Conversation', 'company' => 'Company' }.freeze

  def initialize(account:)
    @account = account
  end

  def perform
    @account.custom_attribute_definitions.order(:id).map do |definition|
      scope = definition.attribute_model.delete_suffix('_attribute')
      counts = { definition_id: definition.id, scope: scope, key: definition.attribute_key, type: definition.attribute_display_type,
                 stored_rows: 0, invalid_rows: 0 }
      MODELS.fetch(scope).constantize.where(account_id: @account.id).find_each do |record|
        attributes = record.custom_attributes
        next unless attributes.key?(definition.attribute_key)

        counts[:stored_rows] += 1
        counts[:invalid_rows] += 1 unless CustomAttributes::ValueContract.valid?(definition, attributes[definition.attribute_key])
      end
      counts
    end
  end
end
