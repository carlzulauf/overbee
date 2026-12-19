# overbee compacts a chat by itself once the model's about to be sent more
# than a threshold of tokens (see Chat#compaction_due?), the model's own,
# set on the Models page or else worked out from its context length, and
# each chat can turn it off. A compaction keeps what triggered it, and the
# model that wrote its summary when it wasn't the chat's own.
class AddAutoCompaction < ActiveRecord::Migration[8.1]
  def change
    add_column :llm_models, :auto_compact, :boolean, null: false, default: true
    add_column :llm_models, :auto_compact_at, :integer
    add_column :chats, :auto_compact, :boolean, null: false, default: true
    add_column :messages, :trigger, :string
    add_column :messages, :trigger_tokens, :integer
    add_reference :messages, :summarizer_model, foreign_key: {to_table: :llm_models, on_delete: :nullify}
  end
end
