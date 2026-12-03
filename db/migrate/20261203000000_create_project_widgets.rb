# The widgets on a project's page (see Widgets): which kind each is, where
# it goes, and its settings. A project gets the default ones the first time
# its page opens, once, so the ones taken off stay off.
class CreateProjectWidgets < ActiveRecord::Migration[8.1]
  def change
    create_table :project_widgets do |t|
      t.references :project, null: false, foreign_key: {on_delete: :cascade}, index: false
      t.string :kind, null: false
      t.integer :position, null: false, default: 0
      t.json :settings, null: false, default: {}
      t.timestamps
      t.index [:project_id, :position]
    end

    add_column :projects, :widgets_set_up_at, :datetime
  end
end
