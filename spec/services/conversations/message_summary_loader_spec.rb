require 'rails_helper'

RSpec.describe Conversations::MessageSummaryLoader do
  let(:account) { create(:account) }
  let(:inbox) { create(:inbox, account: account, channel: create(:channel_api, account: account)) }
  let(:conversations) { create_list(:conversation, 25, account: account, inbox: inbox) }

  shared_examples 'bounded message reads' do |legacy_queries|
    it 'keeps message SELECTs constant for one and 25 conversations, including nested message payloads' do
      conversations.each { |conversation| create(:message, account: account, conversation: conversation) }
      counts = [false, true].product([1, 25]).map do |batched, size|
        rows = conversations.first(size)
        queries = []
        subscriber = lambda do |*, event|
          queries << event[:sql] if event[:sql].match?(/\ASELECT.*\bmessages\b/im)
        end
        ActiveRecord::Base.uncached do
          ActiveSupport::Notifications.subscribed(subscriber, 'sql.active_record') do
            summaries = described_class.load(rows) if batched
            rows.each do |conversation|
              locals = { conversation: conversation }
              locals[:message_summary] = summaries.fetch(conversation.id) if batched
              ApplicationController.render(partial: 'api/v1/conversations/partials/conversation', formats: [:json], locals: locals)
            end
          end
        end
        queries.size
      end

      expect(counts).to eq([legacy_queries, legacy_queries * 25, 2, 2])
    end
  end

  it_behaves_like 'bounded message reads', 5

  context 'with a channel reply window' do
    let(:inbox) do
      create(:inbox, account: account, channel: create(:channel_api, account: account, additional_attributes: { agent_reply_time_window: '12' }))
    end

    it_behaves_like 'bounded message reads', 6
  end

  it 'returns exactly the legacy JSON for empty, activity-only, unread, attached and tied seed messages' do
    rows = create_list(:conversation, 5, account: account, inbox: inbox)
    create(:message, conversation: rows[1], account: account, message_type: :activity)
    rows[2].update!(agent_last_seen_at: 1.hour.ago)
    create(:message, conversation: rows[2], account: account, created_at: 2.hours.ago)
    12.times do |index|
      create(:message, conversation: rows[2], account: account, created_at: 30.minutes.ago + index.seconds, private: index.even?)
    end
    create(:message, :with_attachment, conversation: rows[3], account: account)
    tied = Time.current.change(usec: 0)
    create(:message, conversation: rows[4], account: account, created_at: tied, message_type: :activity)
    seed = create(:message, conversation: rows[4], account: account, created_at: tied, content_type: :input_csat)
    # A mismatched tenant row must never become the seed, non-activity message or unread count.
    foreign = create(:message, conversation: rows[4], account: account)
    foreign.update_columns(account_id: create(:account).id, created_at: 1.minute.from_now) # rubocop:disable Rails/SkipsModelValidations
    summaries = described_class.load(rows)

    rows.each do |conversation|
      legacy = ApplicationController.render(partial: 'api/v1/conversations/partials/conversation', formats: [:json],
                                            locals: { conversation: conversation })
      batched = ApplicationController.render(partial: 'api/v1/conversations/partials/conversation', formats: [:json],
                                             locals: { conversation: conversation, message_summary: summaries.fetch(conversation.id) })
      expect(JSON.parse(batched)).to eq(JSON.parse(legacy))
    end
    expect(summaries.fetch(rows[0].id)[:messages]).to eq([])
    expect(summaries.fetch(rows[1].id)[:last_non_activity_message]).to be_nil
    expect(summaries.fetch(rows[2].id)[:unread_count]).to eq(10)
    expect(summaries.fetch(rows[4].id)[:messages].sole[:id]).to eq(seed.id)
  end
end
