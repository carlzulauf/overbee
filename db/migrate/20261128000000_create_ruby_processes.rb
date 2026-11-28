# A resident Ruby process on a host: one per chat, running its scripts,
# or one for a project's REPL (see Rbbot::Resident). A record is one
# process's life, so a chat's earlier ones say what its new one lost.
class CreateRubyProcesses < ActiveRecord::Migration[8.1]
  def change
    create_table :ruby_processes do |t|
      t.references :host, null: false, foreign_key: {on_delete: :cascade}
      t.references :project, foreign_key: {on_delete: :cascade}
      t.references :chat, foreign_key: {on_delete: :cascade}
      t.string :name, null: false
      t.integer :pid
      t.string :ruby
      t.string :status, null: false, default: "running"
      t.datetime :started_at, null: false
      t.datetime :last_activity_at
      t.integer :scripts_count, null: false, default: 0
      t.integer :memory, limit: 8
      t.boolean :repl, null: false, default: false
      t.timestamps
    end
    add_index :ruby_processes, [:host_id, :name, :status]

    add_column :scripts, :value, :text
    add_column :scripts, :definitions, :json
    add_reference :scripts, :ruby_process, foreign_key: false
  end
end
