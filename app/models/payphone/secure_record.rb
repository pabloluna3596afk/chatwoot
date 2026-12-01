class Payphone::SecureRecord < ApplicationRecord
  self.abstract_class = true

  # These internal records have no public API. Never let include/methods options
  # expand an accidental serialization into credentials or personal data.
  def serializable_hash(_options = nil)
    %w[id account_id created_at updated_at].index_with { |key| self[key] }
  end
end
