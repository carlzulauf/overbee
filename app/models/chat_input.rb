# What a user's typed in a chat's message input and hasn't sent, or, with no
# chat, in the project's new chat's. The page saves it as it's typed
# (saved_input.js), so it's there when they come back, in any browser. It
# isn't a draft chat (see Chat), and the model never sees it.
#
# Saves can arrive out of order, and after the message they're of is sent,
# so each has the browser it's from (client) and when it was typed there
# (version), and one older than what that browser last saved is ignored.
# That's why a sent message leaves its input blank, rather than deleting it.
# Between browsers, whose clocks differ, the last to arrive is kept.
class ChatInput < ApplicationRecord
  belongs_to :user
  belongs_to :project
  belongs_to :chat, optional: true

  def self.keep!(user:, project:, content:, chat: nil, client: nil, version: nil)
    input = find_or_create_by!(user:, project:, chat:)
    input.with_lock { input.keep!(content:, client:, version:) }
    input
  end

  def keep!(content:, client:, version:)
    return if client.present? && client == self.client && version.to_i < self.version
    update!(content: content.to_s, client: client.presence, version: version.to_i)
  end
end
