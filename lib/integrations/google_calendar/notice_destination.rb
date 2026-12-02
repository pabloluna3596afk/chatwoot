class Integrations::GoogleCalendar::NoticeDestination
  def initialize(account:, user:, contact:)
    @account = account
    @user = user
    @contact = contact
    @account_user = @account.account_users.find_by!(user_id: @user.id)
  end

  # Preview and delivery resolve the same destination without writing on GET.
  def resolve
    conversation = @contact.conversations.order(created_at: :desc, id: :desc).first || new_conversation
    return unless conversation

    context = { user: @user, account: @account, account_user: @account_user }
    Pundit.authorize(context, conversation, :show?)
    conversation
  end

  private

  def new_conversation
    return if @contact.phone_number.blank?

    inboxes = @account_user.administrator? ? @account.inboxes : @user.inboxes.where(account_id: @account.id)
    inbox = inboxes.where(channel_type: 'Channel::Whatsapp')
                   .joins('INNER JOIN channel_whatsapp ON channel_whatsapp.id = inboxes.channel_id')
                   .where(channel_whatsapp: { provider: 'whatsapp_cloud' }).order(:id).first
    return unless inbox

    contact_inbox = @contact.contact_inboxes.find_or_initialize_by(inbox: inbox)
    contact_inbox.source_id = @contact.phone_number.delete_prefix('+') if contact_inbox.new_record?
    @account.conversations.new(contact: @contact, inbox: inbox, contact_inbox: contact_inbox, assignee: @user)
  end
end
