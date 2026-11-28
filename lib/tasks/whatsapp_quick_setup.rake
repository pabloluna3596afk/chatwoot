namespace :whatsapp do
  desc 'Enable quick setup for existing accounts and future signups (DRY_RUN=true by default)'
  task enable_quick_setup: :environment do
    dry_run = ENV.fetch('DRY_RUN', 'true') != 'false'
    feature = 'whatsapp_embedded_signup_inbox_creation'
    defaults = InstallationConfig.find_by!(name: 'ACCOUNT_LEVEL_FEATURE_DEFAULTS')
    defaults.with_lock do
      features = defaults.value
      entry = features.find { |item| item.fetch('name') == feature }
      puts "DRY_RUN=#{dry_run} default #{feature}: #{entry.fetch('enabled')} -> true"
      unless dry_run
        entry['enabled'] = true
        defaults.update!(value: features)
      end
    end

    Account.find_each do |account|
      account.with_lock do
        next if account.feature_enabled?(feature)

        puts "DRY_RUN=#{dry_run} account=#{account.id} #{feature}: false -> true"
        unless dry_run
          account.enable_features(feature)
          account.save!
        end
      end
    end
  end
end
