# A Claude chat's session in Claude Code, which its next reply resumes: the
# session's id, the server (the account) it belongs to, since another
# account can't resume it, and the last message recorded while it was in
# use, so what's been said since, by another model, say, can be given to it.
# A server deleted leaves its chats, which start a new session if they come
# back to Claude.
class AddClaudeSessionsToChats < ActiveRecord::Migration[8.1]
  def change
    add_column :chats, :claude_session_id, :string
    add_reference :chats, :claude_model_server, foreign_key: { to_table: :model_servers, on_delete: :nullify }
    add_column :chats, :claude_session_message_id, :integer
  end
end
