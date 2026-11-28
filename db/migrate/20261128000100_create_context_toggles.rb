# The skills, extensions and tools turned off for rbbot's chats on the
# settings page (see ContextToggle): a row is one that's off, so a new one
# is on until it's turned off
class CreateContextToggles < ActiveRecord::Migration[8.1]
  def change
    create_table :context_toggles do |t|
      t.string :kind, null: false
      t.string :name, null: false
      t.timestamps
    end
    add_index :context_toggles, [:kind, :name], unique: true
  end
end
