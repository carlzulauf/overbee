# A wait the model set with the wait tool: overbee wakes the chat with a
# message when it's over (see ChatWait)
class CreateChatWaits < ActiveRecord::Migration[8.1]
  def change
    create_table :chat_waits do |t|
      t.references :chat, null: false, foreign_key: {on_delete: :cascade}
      t.integer :tool_call_id
      t.string :status, null: false, default: "waiting"
      t.text :note, null: false
      t.datetime :wake_at, null: false
      t.text :condition
      t.integer :check_every
      t.datetime :next_check_at
      t.integer :checks_count, null: false, default: 0
      t.integer :failed_checks, null: false, default: 0
      t.datetime :last_checked_at
      t.text :last_output
      t.string :woke_because
      t.datetime :ended_at
      t.timestamps
    end
    add_index :chat_waits, [:status, :wake_at]
  end
end
