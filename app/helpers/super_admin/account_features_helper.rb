module SuperAdmin::AccountFeaturesHelper
  def self.feature_help_urls
    YAML.safe_load(Rails.root.join('config/feature_help_urls.yml').read).freeze
  end

  def self.feature_icons
    YAML.safe_load(Rails.root.join('app/helpers/super_admin/account_feature_icons.yml').read).freeze
  end

  CATEGORY_ORDER = %w[
    channels
    conversations
    contacts
    ai
    reports
    security
    integrations
    branding
  ].freeze

  CATEGORY_LABELS = {
    'channels' => 'Channels',
    'conversations' => 'Conversations & inbox',
    'contacts' => 'Contacts & CRM',
    'ai' => 'AI / Captain',
    'reports' => 'Reports & search',
    'security' => 'Security & access',
    'integrations' => 'Integrations',
    'branding' => 'Branding & misc'
  }.freeze

  PLAN_TIER_LABELS = {
    'startups' => 'Startups',
    'business' => 'Business',
    'enterprise' => 'Enterprise'
  }.freeze

  def self.account_features
    YAML.safe_load(Rails.root.join('config/features.yml').read).freeze
  end

  def self.account_premium_features
    account_features.filter { |feature| premium_feature?(feature) }.pluck('name')
  end

  def self.premium_feature?(feature)
    feature['premium'] == true || feature_plan_tier(feature['name']).present?
  end

  def self.feature_metadata
    icons = feature_icons
    help_urls = feature_help_urls
    account_features.each_with_object({}) do |feature, hash|
      hash[feature['name']] = {
        display_name: feature['display_name'],
        description: feature['description'].to_s,
        category: feature['category'].presence || 'branding',
        icon: icons.fetch(feature['name']),
        help_url: help_urls[feature['name']],
        plan_tier_label: PLAN_TIER_LABELS[feature_plan_tier(feature['name'])],
        premium: premium_feature?(feature),
        plan_tier: feature_plan_tier(feature['name'])
      }
    end
  end

  def self.feature_plan_tier(feature_name)
    return 'startups' if Enterprise::Billing::ReconcilePlanFeaturesService::STARTUP_PLAN_FEATURES.include?(feature_name)
    return 'business' if Enterprise::Billing::ReconcilePlanFeaturesService::BUSINESS_PLAN_FEATURES.include?(feature_name)
    return 'enterprise' if Enterprise::Billing::ReconcilePlanFeaturesService::ENTERPRISE_PLAN_FEATURES.include?(feature_name)

    nil
  end

  def self.filter_internal_features(features)
    return features if ChatwootApp.chatwoot_cloud?

    internal_features = account_features.select { |f| f['chatwoot_internal'] }.pluck('name')
    features.except(*internal_features)
  end

  def self.filter_deprecated_features(features)
    deprecated_features = account_features.select { |f| f['deprecated'] }.pluck('name')
    features.except(*deprecated_features)
  end

  def self.grouped_features(features)
    visible = filter_deprecated_features(filter_internal_features(features))
    items = feature_metadata.filter_map do |key, metadata|
      next unless visible.key?(key)

      metadata.merge(key: key, enabled: visible[key])
    end
    groups = items.group_by { |item| item[:category] }
    CATEGORY_ORDER.filter_map do |key|
      next unless groups.key?(key)

      { key: key, label: CATEGORY_LABELS.fetch(key), items: groups[key].sort_by { |item| item[:display_name].downcase } }
    end
  end
end
