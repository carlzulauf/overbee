# Every script rbbot runs, or refuses to, kept for reading and searching
class CreateScripts < ActiveRecord::Migration[8.1]
  def change
    create_table :scripts do |t|
      # execute_ruby, read_file, edit_file, the environment probe and so on
      t.string :tool, null: false
      # running, ran, timed_out, stopped, failed (couldn't start), rejected (by the
      # linter) or declined (by me)
      t.string :status, null: false
      t.text :source, null: false
      t.text :source_run
      t.json :lint
      t.text :stdout
      t.text :stderr
      t.integer :exit_status
      t.float :duration
      # Why it was declined, or how its output was cut short
      t.text :note
      # The model that wrote it, as the chat named it
      t.string :model
      t.string :host_name, null: false
      t.string :directory, null: false
      # Associations come with the chat's own records
      t.integer :chat_id
      t.integer :tool_call_id
      t.timestamps
    end
    add_index :scripts, :chat_id
    add_index :scripts, :tool_call_id

    # Kept in sync by Script's callbacks, since schema.rb can't hold triggers
    create_virtual_table :scripts_search, :fts5, ["source", "output", "tokenize = 'porter unicode61'"]
  end
end
