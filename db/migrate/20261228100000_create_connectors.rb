# MCP servers rbbot connects to (see Connector), and the ones a chat has,
# and a project's new chats start with
class CreateConnectors < ActiveRecord::Migration[8.1]
  def change
    create_table :connectors do |t|
      t.string :name, null: false
      t.string :slug, null: false
      t.string :url, null: false
      t.string :auth, null: false, default: "oauth"
      t.string :header_name
      t.text :header_value
      t.text :oauth_client
      t.text :oauth_tokens
      t.text :oauth_pending
      t.string :status, null: false, default: "new"
      t.text :error
      t.json :server_info
      t.text :instructions
      t.json :tools, null: false, default: []
      t.json :tool_policies, null: false, default: {}
      t.datetime :refreshed_at
      t.timestamps
    end
    add_index :connectors, :slug, unique: true

    add_column :chats, :connector_ids, :json, null: false, default: []
    add_column :projects, :connector_ids, :json, null: false, default: []
  end
end
