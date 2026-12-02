# Prepared for operator review only. Never run automatically at deployment.
# Preview: ACCOUNT_IDS=1 DRY_RUN=true bundle exec rails runner scripts/repairs/calendar_template_destinations.rb
# Apply only after approval: ACCOUNT_IDS=1 DRY_RUN=false BACKUP_DIR=/secure/backups bundle exec rails runner ...
require 'json'

ids = ENV.fetch('ACCOUNT_IDS').split(',')
raise ArgumentError, 'ACCOUNT_IDS must contain numeric account ids' unless ids.all? { |id| id.match?(/\A[1-9]\d*\z/) }

dry_run = ENV.fetch('DRY_RUN', 'true')
raise ArgumentError, 'DRY_RUN must be true or false' unless %w[true false].include?(dry_run)

ids.each do |id|
  account = Account.find(id)
  account.with_lock do
    preparation = account.calendar_template_preparation || {}
    sources = preparation.fetch('results', {})
    changes = []
    Calendar::TemplateDefinitions::FUNCTIONS.each_key do |function|
      source = account.whatsapp_template_drafts.find_by(id: sources.dig(function, 'draft_id'))
      next unless source

      account.whatsapp_template_drafts.active.where(source_draft_id: source.id, name: source.name, language: source.language)
             .where.not(waba_id: nil).find_each do |draft|
        channel = draft.destination_channels.order(:id).first!
        resource = account.calendar_template_resources.find_by(function: function, language: draft.language, waba_id: draft.waba_id)
        changes << { draft: draft, channel: channel, function: function, resource: resource }
      end
    end
    puts({ account_id: account.id, dry_run: dry_run, destinations: changes.map { |change| change[:draft].id } }.to_json)
    next if dry_run == 'true'

    backup = {
      account_id: account.id, settings: account.settings,
      drafts: changes.map { |change| change[:draft].attributes },
      resources: account.calendar_template_resources.map(&:attributes)
    }
    backup_dir = File.realpath(ENV.fetch('BACKUP_DIR'))
    backup_file = File.join(backup_dir, "calendar-templates-#{account.id}-#{Time.current.utc.strftime('%Y%m%dT%H%M%S')}-#{SecureRandom.hex(4)}.json")
    File.open(backup_file, File::WRONLY | File::CREAT | File::EXCL, 0o600) { |file| file.write(JSON.pretty_generate(backup)) }
    changes.each do |change|
      draft = change.fetch(:draft)
      # Metadata repair must preserve the revision referenced by the immutable submission.
      draft.update_column(:preferred_channel_id, change.fetch(:channel).id) if draft.preferred_channel_id != change.fetch(:channel).id
      resource = change[:resource]
      if resource && resource.whatsapp_template_draft_id && resource.whatsapp_template_draft_id != draft.id
        raise "Conflicting resource #{resource.id}; explicit operator selection required"
      end
      Calendar::TemplateResources.new(account: account, function: change.fetch(:function), language: draft.language,
                                       channel: change.fetch(:channel)).prepare!(template_name: draft.name, draft: draft)
      Calendar::TemplateDrafts::AutoLinker.new(account: account, waba_id: draft.waba_id).perform
    end
    puts "Backup saved: #{backup_file}"
  end
end
