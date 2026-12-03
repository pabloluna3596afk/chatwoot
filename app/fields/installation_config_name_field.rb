require 'administrate/field/string'

class InstallationConfigNameField < Administrate::Field::String
  def self.field_type
    'string'
  end

  def data
    name = super
    return name unless Payphone::ConfigurationCheck::KEYS.include?(name)

    config = ConfigLoader.new.general_configs.find { |entry| entry['name'] == name }
    I18n.t(config.fetch('display_title'))
  end
end
