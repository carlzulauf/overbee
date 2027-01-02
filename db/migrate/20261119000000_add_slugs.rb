# Slugs for chats and models, which the rbbot CLI takes (see
# doc/completed/rbbot-cli.md). Existing chats and models get theirs, oldest first, as
# they would have been given.
class AddSlugs < ActiveRecord::Migration[8.1]
  # SQLite drops a column by rebuilding the table, and in a transaction its
  # foreign keys can't be turned off first, so rolling back would delete
  # every message (chats' cascade) and every chat's model (llm_models'
  # nullify). Outside one, Rails turns them off.
  disable_ddl_transaction!

  class Chat < ActiveRecord::Base
    self.table_name = "chats"
  end

  class LlmModel < ActiveRecord::Base
    self.table_name = "llm_models"
    belongs_to :model_server, class_name: "AddSlugs::ModelServer"
  end

  class ModelServer < ActiveRecord::Base
    self.table_name = "model_servers"
  end

  def up
    add_column :chats, :slug, :string
    add_index :chats, :slug, unique: true
    add_column :llm_models, :slug, :string
    add_index :llm_models, :slug, unique: true

    taken = Set.new
    LlmModel.includes(:model_server).order(:id).each do |model|
      slug = ::Slug.unused(*::Slug.model_candidates(model.model_id, model.providers, model.zero_retention, model.model_server&.name)) { taken.include?(it) }
      taken << slug
      model.update_column(:slug, slug)
    end

    taken = Set.new
    Chat.order(:id).each do |chat|
      slug = ::Slug.unused(::Slug.from_title(chat.title) || "chat-#{chat.id}") { taken.include?(it) }
      taken << slug
      chat.update_column(:slug, slug)
    end
  end

  def down
    remove_index :llm_models, :slug
    remove_column :llm_models, :slug
    remove_index :chats, :slug
    remove_column :chats, :slug
  end
end
