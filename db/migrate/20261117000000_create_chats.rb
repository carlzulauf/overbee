# rbbot's chats, each in a project, with their messages and the tools the
# model called
class CreateChats < ActiveRecord::Migration[8.1]
  def change
    create_table :chats do |t|
      t.references :project, null: false, foreign_key: { on_delete: :cascade }
      # Kept as a name too, since deleting a server deletes its models
      t.references :llm_model, foreign_key: { on_delete: :nullify }
      t.string :llm_model_name
      t.string :title
      # idle, generating, waiting (on an approval), interrupted or failed
      t.string :status, null: false, default: "idle"
      t.text :error
      t.boolean :auto_run, null: false, default: false
      # The skills the model has loaded, and the host's environment, probed once
      t.json :activated_skills, null: false, default: []
      t.json :environment
      t.datetime :last_message_at
      t.datetime :archived_at
      t.timestamps
    end
    add_index :chats, [:project_id, :archived_at, :last_message_at]

    create_table :messages do |t|
      t.references :chat, null: false, foreign_key: { on_delete: :cascade }
      # user or assistant. A tool's result is kept on its tool call.
      t.string :role, null: false
      t.text :content, null: false, default: ""
      t.text :thinking
      t.string :llm_model_name
      # The request's prompt and the reply, as the provider counted them
      t.integer :input_tokens
      t.integer :output_tokens
      t.integer :cached_tokens
      # The prompt and the reply together, against the model's length then
      t.integer :context_tokens
      t.integer :context_length
      t.float :tokens_per_second
      t.datetime :first_token_at
      t.datetime :last_token_at
      t.boolean :interrupted, null: false, default: false
      t.timestamps
    end

    create_table :tool_calls do |t|
      t.references :message, null: false, foreign_key: { on_delete: :cascade }
      # The provider's id for the call, which its result answers
      t.string :call_id, null: false
      t.string :name, null: false
      t.json :arguments, null: false, default: {}
      # pending, running, waiting (on my approval), done or stopped
      t.string :status, null: false, default: "pending"
      # My answer to an approval: run or reject, with a reason for the model
      t.string :decision
      t.text :reason
      # What I'm asked, in Markdown
      t.text :question
      t.text :result
      t.timestamps
    end
    add_index :tool_calls, [:message_id, :call_id], unique: true

    # Kept in sync by Message's callbacks, since schema.rb can't hold triggers
    create_virtual_table :messages_search, :fts5, ["content", "tokenize = 'porter unicode61'"]
  end
end
