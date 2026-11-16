# OpenRouter's catalog, kept per server: its providers, its models, and which
# providers serve which models, at what price and context length. Its
# configured models become a model id with providers pinned, so the same
# model can be configured more than once.
class CreateModelCatalogs < ActiveRecord::Migration[8.1]
  def change
    create_table :catalog_providers do |t|
      t.references :model_server, null: false, foreign_key: true, index: false
      t.string :slug, null: false
      t.string :name, null: false
      t.string :headquarters
      t.json :datacenters, default: [], null: false
      t.string :privacy_policy_url
      t.index [:model_server_id, :slug], unique: true
    end

    create_table :catalog_models do |t|
      t.references :model_server, null: false, foreign_key: true, index: false
      t.string :model_id, null: false
      t.string :name
      t.integer :context_length
      t.float :input_price
      t.float :output_price
      t.boolean :supports_tools, default: false, null: false
      t.index [:model_server_id, :model_id], unique: true
    end

    create_table :catalog_endpoints do |t|
      t.references :model_server, null: false, foreign_key: true, index: false
      t.string :model_id, null: false
      t.string :provider_slug, null: false
      t.integer :context_length
      t.float :input_price
      t.float :output_price
      t.string :quantization
      t.boolean :supports_tools, default: false, null: false
      t.boolean :zero_retention, default: false, null: false
      t.index [:model_server_id, :model_id, :provider_slug], unique: true, name: "index_catalog_endpoints_uniquely"
    end

    change_table :model_servers do |t|
      t.string :catalog_progress
      t.string :catalog_error
    end

    change_table :llm_models do |t|
      t.json :providers, default: [], null: false
      t.boolean :zero_retention, default: false, null: false
      t.float :input_price
      t.float :output_price
      t.remove_index [:model_server_id, :model_id], unique: true
      t.index [:model_server_id, :model_id, :providers, :zero_retention], unique: true, name: "index_llm_models_uniquely"
    end

    # An OpenRouter server's disabled models were its whole list, which the
    # catalog now keeps. Its enabled ones stay, with no providers pinned.
    reversible do |dir|
      dir.up do
        disabled = "SELECT llm_models.id FROM llm_models JOIN model_servers ON model_servers.id = llm_models.model_server_id " \
          "WHERE model_servers.kind = 'openrouter' AND llm_models.enabled = 0"
        execute "UPDATE chats SET llm_model_id = NULL WHERE llm_model_id IN (#{disabled})"
        execute "DELETE FROM llm_models WHERE id IN (#{disabled})"
      end
    end
  end
end
