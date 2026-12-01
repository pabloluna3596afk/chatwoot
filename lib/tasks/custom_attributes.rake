namespace :custom_attributes do
  desc 'Read-only inventory of invalid legacy custom attributes for an account'
  task :inventory, [:account_id] => :environment do |_task, args|
    account = Account.find(args[:account_id])
    puts JSON.pretty_generate(CustomAttributes::LegacyInventory.new(account: account).perform)
  end
end
