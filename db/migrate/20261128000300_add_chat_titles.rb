# Chat titles and slugs a model writes (see ChatTitle), unless they're
# given by hand, which _custom marks, and the slugs a chat had before,
# which still find it (ChatSlugAlias). The Models page picks the model that
# writes them, as it does the default, by a flag on one model at most.
#
# An existing slug that isn't what its title would give was set by hand.
class AddChatTitles < ActiveRecord::Migration[8.1]
  class MigrationChat < ActiveRecord::Base
    self.table_name = "chats"
  end

  def change
    add_column :chats, :title_custom, :boolean, default: false, null: false
    add_column :chats, :slug_custom, :boolean, default: false, null: false

    add_column :llm_models, :summarizer_model, :boolean, default: false, null: false
    add_index :llm_models, :summarizer_model, unique: true, where: "summarizer_model", name: "index_llm_models_on_one_summarizer"

    create_table :chat_slug_aliases do |t|
      t.references :chat, null: false, foreign_key: true
      t.string :slug, null: false
      t.timestamps
      t.index :slug, unique: true
    end

    reversible do |direction|
      direction.up { mark_custom_slugs }
    end
  end

  private

  def mark_custom_slugs
    MigrationChat.reset_column_information
    MigrationChat.where.not(slug: nil).find_each do |chat|
      base = Slug.from_title(chat.title) || "chat-#{chat.id}"
      automatic = chat.slug == base || chat.slug.match?(/\A#{Regexp.escape(base)}-\d+\z/)
      chat.update_columns(slug_custom: true) unless automatic
    end
  end
end
