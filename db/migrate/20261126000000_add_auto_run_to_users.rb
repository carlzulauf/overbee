# The Auto I toggled last, which new chats start with
class AddAutoRunToUsers < ActiveRecord::Migration[8.1]
  def change
    add_column :users, :auto_run, :boolean, default: false, null: false
  end
end
