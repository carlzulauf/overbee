# How the model's scripts are linted (see Rbbot::LintMode): a default for
# every model, kept in settings, a table of app-wide preferences by key,
# and a model's own, which overrides it, or null for the default
class AddLintModes < ActiveRecord::Migration[8.1]
  def change
    create_table :settings do |t|
      t.string :key, null: false, index: {unique: true}
      t.json :value
      t.timestamps
    end
    add_column :llm_models, :lint_mode, :string
  end
end
