class Captain::Tools::Copilot::GetContactService < Captain::Tools::BaseTool
  def self.name
    'get_contact'
  end
  description 'Get details of a contact including their profile information'
  parameter :contact_id, type: :number, description: 'The ID of the contact to retrieve', required: true

  def execute(contact_id:)
    contact = Captain::Copilot::Resources::Contacts.new(account: @assistant.account, user: @user).scope.find_by(id: contact_id)
    return 'Contact not found' if contact.nil?

    contact.to_llm_text(exclude_custom_attributes: true)
  end

  def active?
    user_has_permission('contact_manage')
  end
end
