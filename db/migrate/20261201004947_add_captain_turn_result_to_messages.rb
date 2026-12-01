class AddCaptainTurnResultToMessages < ActiveRecord::Migration[7.2]
  def change
    add_column :messages, :captain_turn_result, :jsonb
  end
end
