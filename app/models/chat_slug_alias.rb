# A slug a chat had before, which still finds it (see Chat.find_by_slug),
# so `rbbot --resume` goes on working after its title, and slug, are
# written again. A chat's own slug wins over another's alias: an alias is
# dropped when a chat takes it as its slug.
class ChatSlugAlias < ApplicationRecord
  belongs_to :chat

  validates :slug, presence: true, uniqueness: true
end
