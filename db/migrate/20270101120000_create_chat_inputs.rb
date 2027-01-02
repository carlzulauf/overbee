# What's typed in a chat's message input, or a project's new chat's, and not
# sent yet (see ChatInput)
class CreateChatInputs < ActiveRecord::Migration[8.1]
  def change
    create_table :chat_inputs do |t|
      t.references :user, null: false, index: false, foreign_key: {on_delete: :cascade}
      t.references :project, null: false, foreign_key: {on_delete: :cascade}
      t.references :chat, foreign_key: {on_delete: :cascade}
      t.text :content, null: false, default: ""
      t.string :client
      t.bigint :version, null: false, default: 0
      t.timestamps
    end
    add_index :chat_inputs, [:user_id, :chat_id], unique: true, where: "chat_id IS NOT NULL"
    add_index :chat_inputs, [:user_id, :project_id], unique: true, where: "chat_id IS NULL", name: "index_chat_inputs_on_new_chat"
  end
end
