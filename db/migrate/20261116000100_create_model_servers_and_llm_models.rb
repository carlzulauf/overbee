class CreateModelServersAndLlmModels < ActiveRecord::Migration[8.1]
  def change
    create_table :model_servers do |t|
      t.string :name, null: false, index: { unique: true }
      t.string :base_url, null: false
      t.text :api_key
      t.string :kind, null: false
      t.datetime :refreshed_at
      t.timestamps
    end

    create_table :llm_models do |t|
      t.references :model_server, null: false, foreign_key: true
      t.string :model_id, null: false
      t.string :name
      t.boolean :enabled, default: false, null: false
      t.boolean :missing, default: false, null: false
      t.integer :context_length
      t.integer :max_context_length
      t.integer :context_length_override
      t.boolean :supports_tools
      t.timestamps
      t.index [:model_server_id, :model_id], unique: true
    end
  end
end
