namespace :captain do
  desc 'Provision visible default assistants (DRY_RUN=true by default; ACCOUNT_IDS=1,2; DRY_RUN=false requires ids)'
  task provision_default_assistants: :environment do
    mode = ENV.fetch('DRY_RUN', 'true')
    raise ArgumentError, 'DRY_RUN must be true or false' unless %w[true false].include?(mode)

    ids = ENV.fetch('ACCOUNT_IDS', nil)
    raise ArgumentError, 'ACCOUNT_IDS must be comma-separated positive integers' if ids && !ids.match?(/\A[1-9]\d*(,[1-9]\d*)*\z/)
    raise ArgumentError, 'ACCOUNT_IDS is required for execution' if mode == 'false' && ids.nil?

    accounts = Account.all
    if ids
      requested_ids = ids.split(',').map(&:to_i).uniq
      accounts = accounts.where(id: requested_ids)
      raise ArgumentError, 'ACCOUNT_IDS contains unknown accounts' unless accounts.count == requested_ids.length
    end

    counts = Hash.new(0)
    accounts.find_each do |account|
      result = Captain::DefaultAssistantProvisioner.new(account: account).perform(include_existing: true, dry_run: mode == 'true')
      counts[result] += 1
      puts "account=#{account.id} result=#{result} dry_run=#{mode}"
    end
    puts "total=#{counts.values.sum} counts=#{counts.sort.to_h.to_json} dry_run=#{mode}"
  end
end
