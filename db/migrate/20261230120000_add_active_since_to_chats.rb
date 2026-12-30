# When a chat started working (generating, or waiting on an approval), so
# the sidebar can keep its working chats in the order they started rather
# than letting them jump about with each message (see Chat#active_since).
class AddActiveSinceToChats < ActiveRecord::Migration[8.1]
  def up
    add_column :chats, :active_since, :datetime
    execute <<~SQL
      UPDATE chats SET active_since = coalesce(last_message_at, updated_at)
      WHERE status IN ('generating', 'waiting')
    SQL
  end

  def down
    remove_column :chats, :active_since
  end
end
