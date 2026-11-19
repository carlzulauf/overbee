# The default model, which a new chat starts on. One at most.
class AddDefaultModelToLlmModels < ActiveRecord::Migration[8.1]
  def change
    add_column :llm_models, :default_model, :boolean, default: false, null: false
    add_index :llm_models, :default_model, unique: true, where: "default_model", name: "index_llm_models_on_one_default"
  end
end
