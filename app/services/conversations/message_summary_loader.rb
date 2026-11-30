# Request-local summaries for an already authorized, paginated conversation list.
# Lateral reads keep each history bounded; no messages association is populated.
class Conversations::MessageSummaryLoader
  def self.load(conversations)
    new(conversations).load
  end

  def initialize(conversations)
    @conversations = conversations.to_a
  end

  def load
    return {} if @conversations.empty?

    rows = summary_rows
    messages = Message.where(id: rows.flat_map { |row| row.first(3) }.compact)
                      .includes(:sender, attachments: { file_attachment: :blob }).index_by(&:id)
    @conversations.zip(rows).to_h do |conversation, (latest_id, non_activity_id, incoming_id, unread_count)|
      latest = messages[latest_id]
      non_activity = messages[non_activity_id]
      [latest, non_activity].compact.each { |message| message.conversation = conversation }
      [conversation.id, { messages: latest ? [latest.push_event_data(unread_count: unread_count)] : [],
                          last_non_activity_message: non_activity&.push_event_data(unread_count: unread_count), unread_count: unread_count,
                          can_reply: Conversations::MessageWindowService.new(conversation, last_incoming_message: messages[incoming_id]).can_reply? }]
    end
  end

  private

  def summary_rows
    columns = ['latest.id', 'non_activity.id', 'incoming.id', 'unread.count'].map { |column| Arel.sql(column) }
    rows = Conversation.where(id: @conversations.map(&:id)).joins(message_selections).pluck(:id, *columns).index_by(&:first)
    @conversations.map { |conversation| rows.fetch(conversation.id).drop(1) }
  end

  def message_selections
    # Keep the original non-activity ordering (created_at DESC only), including ties.
    scope = Message.where('messages.conversation_id = conversations.id AND messages.account_id = conversations.account_id').select(:id).limit(1)
    latest = scope.reorder(created_at: :desc, id: :desc)
    non_activity = scope.non_activity_messages
    incoming = scope.incoming.reorder(created_at: :desc)
    unread = scope.incoming.where('conversations.agent_last_seen_at IS NULL OR messages.created_at > conversations.agent_last_seen_at')
                  .reorder(created_at: :desc).limit(10)
    "LEFT JOIN LATERAL (#{latest.to_sql}) latest ON TRUE " \
      "LEFT JOIN LATERAL (#{non_activity.to_sql}) non_activity ON TRUE " \
      "LEFT JOIN LATERAL (#{incoming.to_sql}) incoming ON TRUE " \
      "CROSS JOIN LATERAL (SELECT COUNT(*) AS count FROM (#{unread.to_sql}) unread_messages) unread"
  end
end
