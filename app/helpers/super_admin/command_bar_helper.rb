module SuperAdmin::CommandBarHelper
  def command_groups
    [
      { label: t('super_admin.command_bar.go_to'), commands: primary_nav_items },
      { label: t('super_admin.command_bar.create'), commands: create_commands },
      { label: t('super_admin.navigation.settings'), commands: settings_nav_items },
      { label: t('super_admin.navigation.monitor'), commands: monitor_nav_items },
      { label: t('super_admin.navigation.theme.label'), commands: theme_commands },
      { label: t('super_admin.navigation.account'), commands: session_commands }
    ]
  end

  def result_commands(resource, records)
    controller = "/#{namespace}/#{resource}"
    commands = records.first(SuperAdmin::SearchService::RESULTS_LIMIT).map do |record|
      { label: record.name, hint: [record.try(:email), "##{record.id}"].compact.join(' · '),
        url: url_for(controller: controller, action: :show, id: record.id), icon: SuperAdmin::NavigationHelper::NAV_ICONS[resource.to_s] }
    end
    return commands if records.size <= SuperAdmin::SearchService::RESULTS_LIMIT

    commands << { label: t('super_admin.command_bar.see_all', resource: display_resource_name(resource).downcase),
                  url: url_for(controller: controller, action: :index, search: params[:q]), icon: 'i-lucide-list' }
  end

  private

  def create_commands
    nav_resources.select { |resource| existing_action?(resource, :new) && accessible_action?(resource, :new) }.map do |resource|
      { label: t('administrate.actions.new_resource', name: resource.singularize.titleize.downcase),
        url: [:new, namespace, resource.singularize.to_sym], icon: 'i-lucide-plus' }
    end
  end

  def theme_commands
    [
      { label: t('super_admin.navigation.theme.system'), icon: 'i-lucide-monitor', data: { theme_value: 'system' } },
      { label: t('super_admin.navigation.theme.light'), icon: 'i-lucide-sun', data: { theme_value: 'light' } },
      { label: t('super_admin.navigation.theme.dark'), icon: 'i-lucide-moon', data: { theme_value: 'dark' } }
    ]
  end

  def session_commands
    [
      { label: t('super_admin.navigation.profile'), url: super_admin_user_path(current_super_admin), icon: 'i-lucide-user' },
      { label: t('super_admin.navigation.agent_dashboard'), url: '/', icon: 'i-lucide-message-circle' },
      { label: t('super_admin.navigation.logout'), url: super_admin_logout_path, icon: 'i-lucide-log-out' }
    ]
  end

end
