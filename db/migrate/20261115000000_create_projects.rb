# The projects overbee has touched, each a directory on a host, which chats
# will belong to
class CreateProjects < ActiveRecord::Migration[8.1]
  def change
    create_table :projects do |t|
      t.references :host, null: false, foreign_key: { on_delete: :cascade }, index: false
      t.string :key, null: false
      t.string :directory, null: false
      t.datetime :accessed_at
      t.timestamps
    end
    add_index :projects, [:host_id, :key], unique: true
    add_index :projects, [:host_id, :directory]
  end
end
