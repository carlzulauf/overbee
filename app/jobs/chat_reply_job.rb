# The model's reply to a chat, in Active Job's async thread pool rather than
# the request, so it goes on when the tab closes (see ChatReply)
class ChatReplyJob < ApplicationJob
  def perform(chat_id)
    chat = Chat.find_by(id: chat_id) or return
    ChatReply.new(chat).run
  end
end
