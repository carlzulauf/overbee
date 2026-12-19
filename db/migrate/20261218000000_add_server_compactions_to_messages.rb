# A compaction a model server made itself, as Claude Code does as the
# context nears its window, recorded where it happened (see
# Chat#server_compacted!): compaction_details says who made it and how,
# and claude_uuid, the uuid of the entry in Claude Code's transcript that a
# message started at, finds the messages it kept verbatim after its summary.
class AddServerCompactionsToMessages < ActiveRecord::Migration[8.1]
  def change
    add_column :messages, :claude_uuid, :string
    add_column :messages, :compaction_details, :json
    add_index :messages, [:chat_id, :claude_uuid]
  end
end
