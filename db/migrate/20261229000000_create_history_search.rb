# One full-text index over what's in chats (see HistorySearch), in place of
# messages_search and scripts_search: messages, their thinking, the scripts
# models ran with execute_ruby, and their other tool calls, ranked together.
# A row's id is its record's id * 8 plus its kind's code, so a record's row
# is found without a scan. search_scripts is now search_history, so a toggle
# that turned it off carries over.
class CreateHistorySearch < ActiveRecord::Migration[8.1]
  COLUMNS = ["body", "kind UNINDEXED", "record_id UNINDEXED", "chat_id UNINDEXED", "created_at UNINDEXED", "tokenize = 'porter unicode61'"]

  def up
    create_virtual_table :history_search, :fts5, COLUMNS
    backfill
    drop_table :messages_search
    drop_table :scripts_search
    execute "UPDATE context_toggles SET name = 'search_history' WHERE kind = 'tool' AND name = 'search_scripts'"
  end

  def down
    execute "UPDATE context_toggles SET name = 'search_scripts' WHERE kind = 'tool' AND name = 'search_history'"
    create_virtual_table :messages_search, :fts5, ["content", "tokenize = 'porter unicode61'"]
    create_virtual_table :scripts_search, :fts5, ["source", "output", "tokenize = 'porter unicode61'"]
    execute "INSERT INTO messages_search (rowid, content) SELECT id, content FROM messages WHERE role != 'compaction'"
    execute <<~SQL
      INSERT INTO scripts_search (rowid, source, output)
      SELECT id, coalesce(nullif(source_run, ''), source), concat_ws(char(10), nullif(stdout, ''), nullif(stderr, '')) FROM scripts
    SQL
    drop_table :history_search
  end

  private

  # As HistorySearch.index writes each row, with the time in epoch seconds
  def backfill
    execute <<~SQL
      INSERT INTO history_search (rowid, body, kind, record_id, chat_id, created_at)
      SELECT id * 8 + 1, content, 'message', id, chat_id, #{epoch("created_at")}
      FROM messages WHERE role != 'compaction' AND content != ''
    SQL
    execute <<~SQL
      INSERT INTO history_search (rowid, body, kind, record_id, chat_id, created_at)
      SELECT id * 8 + 2, thinking, 'thinking', id, chat_id, #{epoch("created_at")}
      FROM messages WHERE thinking IS NOT NULL AND thinking != ''
    SQL
    execute <<~SQL
      INSERT INTO history_search (rowid, body, kind, record_id, chat_id, created_at)
      SELECT id * 8 + 3, concat_ws(char(10), coalesce(nullif(source_run, ''), source), nullif(stdout, ''), nullif(stderr, '')),
        'script', id, chat_id, #{epoch("created_at")}
      FROM scripts WHERE tool = 'execute_ruby'
    SQL
    execute <<~SQL
      INSERT INTO history_search (rowid, body, kind, record_id, chat_id, created_at)
      SELECT tool_calls.id * 8 + 4, concat_ws(char(10), tool_calls.name, tool_calls.arguments, nullif(tool_calls.result, '')),
        'tool', tool_calls.id, messages.chat_id, #{epoch("tool_calls.created_at")}
      FROM tool_calls JOIN messages ON messages.id = tool_calls.message_id
      WHERE tool_calls.name NOT IN ('execute_ruby', 'search_history', 'search_scripts')
    SQL
  end

  def epoch(column) = "CAST(strftime('%s', #{column}) AS INTEGER)"
end
