# == Schema Information
#
# Table name: copilot_threads
#
#  id           :bigint           not null, primary key
#  title        :string           not null
#  created_at   :datetime         not null
#  updated_at   :datetime         not null
#  account_id   :bigint           not null
#  assistant_id :integer
#  user_id      :bigint           not null
#
# Indexes
#
#  index_copilot_threads_on_account_id    (account_id)
#  index_copilot_threads_on_assistant_id  (assistant_id)
#  index_copilot_threads_on_user_id       (user_id)
#
class CopilotThread < ApplicationRecord
  belongs_to :user
  belongs_to :account
  belongs_to :assistant, class_name: 'Captain::Assistant'
  has_many :copilot_messages, dependent: :destroy_async
  has_many :copilot_action_items, class_name: 'LegacyCopilotActionItem', dependent: :destroy_async, inverse_of: :copilot_thread
  has_many :copilot_runs, dependent: :destroy_async

  validates :title, presence: true

  def working?
    last_message = copilot_messages.order(:id).last
    turns = CopilotRun::Turn.unfinished.where(copilot_thread: self)
    awaiting = CopilotRun::Action.awaiting_approval.joins(:copilot_tool_call).select('copilot_tool_calls.copilot_run_id')
    turns.where.not(id: awaiting).exists? ||
      (last_message&.user? && last_message.message['request_type'] == 'reply_suggestion' && last_message.message['status'] != 'stopped')
  end

  # Entry points serialize on the thread, then turn, then account. Tool execution
  # uses that same order because legacy proposal creation also locks the thread.
  def stop
    with_lock do
      CopilotRun::Turn.unfinished.where(copilot_thread: self).order(:id).each(&:stop)
      request = copilot_messages.user.order(:id).last
      if request && !request.copilot_run && copilot_messages.order(:id).last == request
        request.update!(message: request.message.merge('status' => 'stopped'))
      end
    end
  end

  def saved_set(id, types: [CopilotRun::Collection, CopilotRun::Review])
    copilot_runs.where(account: account, user: user, type: types.map(&:sti_name)).find(id)
  end

  def push_event_data
    {
      id: id,
      title: title,
      created_at: created_at.to_i,
      user: user.push_event_data,
      account_id: account_id
    }
  end

  def previous_history
    history = copilot_messages.where(message_type: %w[user assistant])
                              .where("message ->> 'error' IS DISTINCT FROM ?", 'true')
                              .order(created_at: :desc, id: :desc)
                              .limit(Captain::Copilot::Limits::HISTORY_MESSAGES)
                              .map { |copilot_message| { content: copilot_message.message['content'], role: copilot_message.message_type } }
    history.reverse!
    history.shift while history.sum { |item| item[:content].to_s.length } > Captain::Copilot::Limits::HISTORY_CHARACTERS
    history.shift while history.first && history.first[:role] != 'user'
    history
  end
end
