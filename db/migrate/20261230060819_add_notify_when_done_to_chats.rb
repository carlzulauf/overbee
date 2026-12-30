class AddNotifyWhenDoneToChats < ActiveRecord::Migration[8.1]
  def change
    add_column :chats, :notify_when_done, :boolean, null: false, default: false
  end
end
