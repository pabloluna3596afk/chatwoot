class DataImport::CsvRowNormalizer
  DOCUMENT_NUMBER_HEADERS = %w[
    document_number
    documento
    numero_documento
    num_documento
    cedula
    dni
    ruc
    nit
    id_document
    document
  ].freeze
  STANDARD_HEADERS = %w[id identifier document_number email name phone_number company_name city labels].freeze

  def self.normalize(row, custom_keys: [], definitions: [])
    normalized = normalize_headers(row, custom_keys + definitions.pluck(:attribute_key))
    definitions.each do |definition|
      key = definition.attribute_key
      normalized[key] = CustomAttributes::ValueContract.decode(definition, normalized[key]) if normalized.key?(key)
    end
    normalized
  end

  def self.normalize_headers(row, custom_keys)
    row.each_with_object(ActiveSupport::HashWithIndifferentAccess.new) do |(key, value), normalized|
      target = header_key(key, custom_keys)
      raise ActionController::ParameterMissing, I18n.t('errors.custom_attribute_value.csv_collision', key: target) if normalized.key?(target)

      normalized[target] = value
    end
  end

  def self.header_key(key, custom_keys)
    exact_key = key.to_s.delete_prefix("\uFEFF")
    if custom_keys.include?(exact_key)
      if STANDARD_HEADERS.include?(exact_key)
        raise ActionController::ParameterMissing, I18n.t('errors.custom_attribute_value.csv_collision', key: exact_key)
      end

      return exact_key
    end

    candidate = normalize_key(exact_key)
    STANDARD_HEADERS.include?(candidate) ? candidate : exact_key
  end

  def self.normalize_key(key)
    raw = key.to_s.delete_prefix("\uFEFF").strip.downcase
    normalized = raw.tr(':', '_').gsub(/[\s-]+/, '_')
    return 'document_number' if DOCUMENT_NUMBER_HEADERS.include?(normalized)

    normalized
  end
end
