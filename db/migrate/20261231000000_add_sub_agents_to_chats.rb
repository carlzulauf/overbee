# Chats that start other chats (see doc/ongoing/sub-agents/index.html): a child
# chat's parent, the parent's spawn_agent call that started it, who started
# the turn it's on (its report goes to the parent when the parent did),
# whether it's asked the parent a question that's not been answered, and the
# last message it reported, so a report is sent once. Messages, and those
# queued, keep who they're from.
#
# Outside a transaction, since adding a foreign key to chats rebuilds it
# (see ForeignKeysOffForRebuilds): run in one, this deleted production's messages.
class AddSubAgentsToChats < ActiveRecord::Migration[8.1]
  disable_ddl_transaction!

  def change
    add_reference :chats, :parent, foreign_key: {to_table: :chats, on_delete: :nullify}, index: true
    add_column :chats, :spawned_by_tool_call_id, :integer
    add_column :chats, :turn_origin, :string
    add_column :chats, :awaiting_parent, :boolean, default: false, null: false
    add_column :chats, :last_reported_message_id, :integer
    add_column :messages, :origin, :string
    add_column :queued_messages, :origin, :string
  end
end
