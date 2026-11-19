# Messages I've sent while the model was replying, kept apart from the
# chat's messages until the reply's done, when they're sent together
class CreateQueuedMessages < ActiveRecord::Migration[8.1]
  def change
    create_table :queued_messages do |t|
      t.references :chat, null: false, foreign_key: { on_delete: :cascade }
      t.text :content, null: false
      t.timestamps
    end
  end
end
