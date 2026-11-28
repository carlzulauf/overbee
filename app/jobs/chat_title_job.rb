# Writes a chat's title and slug again (see Chat#retitle!), after my first
# message, or when I ask. One the summarizer couldn't write is logged, and
# the chat keeps the one it had.
class ChatTitleJob < ApplicationJob
  def perform(chat_id)
    chat = Chat.find_by(id: chat_id) or return
    chat.retitle!
  rescue ChatTitle::Error => e
    Rails.logger.warn "[overbee] chat title chat=#{chat_id}: #{e.message}"
  end
end
