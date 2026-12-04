# A chat saved as a draft, from the new chat page: its messages wait,
# queued, until it's started (see Chat#start_draft!)
class AddDraftToChats < ActiveRecord::Migration[8.1]
  def change
    add_column :chats, :draft, :boolean, default: false, null: false
  end
end
