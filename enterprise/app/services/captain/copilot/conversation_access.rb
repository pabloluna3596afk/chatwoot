module Captain::Copilot::ConversationAccess
  private

  def accessible_conversation(account:, user:, display_id:)
    accessible_conversations(account: account, user: user).find_by(display_id: display_id)
  end

  def accessible_conversations(account:, user:)
    return account.conversations.none unless user && account.account_users.exists?(user_id: user.id)

    Conversations::PermissionFilterService.new(account.conversations, user, account).perform
  end
end
