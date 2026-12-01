module Captain::Conversation::TurnExecution
  private

  # A session lock excludes duplicate executions without locking the conversation
  # during model generation: a human can still take over immediately. Postgres
  # releases it if the worker's connection dies.
  def with_turn_execution_lock
    prepare_turn(*arguments) unless defined?(@captain_turn)
    return unless @captain_turn

    identity = [arguments.first.id, @captain_turn.values_at('assignment', 'connection', 'message_id', 'assistant_id')]
    key = Digest::SHA256.digest("captain-turn:#{identity.to_json}").unpack1('q>')
    ActiveRecord::Base.connection_pool.with_connection do |connection|
      acquired = connection.select_value("SELECT pg_try_advisory_lock(#{key})")
      begin
        yield if acquired
      ensure
        connection.execute("SELECT pg_advisory_unlock(#{key})") if acquired
      end
    end
  end

  def complete_turn!(conversation, message)
    result = { 'turn' => @captain_turn, 'message_id' => message.id }
    incoming = conversation.messages.lock.find(@captain_turn.fetch('message_id'))
    # Internal consumption bookkeeping must not emit a customer message update.
    incoming.update_columns(captain_turn_result: result) # rubocop:disable Rails/SkipsModelValidations
  end
end
