# How hard a Claude chat's model works on a reply, as claude's --effort
# takes it, picked beside the model. Other models don't use it.
class AddEffortToChats < ActiveRecord::Migration[8.1]
  def change
    add_column :chats, :effort, :string, default: "medium", null: false
  end
end
