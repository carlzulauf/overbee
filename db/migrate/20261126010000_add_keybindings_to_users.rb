# The keyboard shortcuts I've rebound, apart from the defaults (see Keybindings)
class AddKeybindingsToUsers < ActiveRecord::Migration[8.1]
  def change
    add_column :users, :keybindings, :json, default: {}, null: false
  end
end
