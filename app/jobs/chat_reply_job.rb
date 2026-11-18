# The model's reply to a chat, in Active Job's async thread pool rather than
# the request, so it goes on when the tab closes (see ChatReply). A model on
# a Claude server replies through claude (see ClaudeReply).
class ChatReplyJob < ApplicationJob
  def perform(chat_id)
    chat = Chat.find_by(id: chat_id) or return
    reply = chat.llm_model&.model_server&.claude? ? ClaudeReply : ChatReply
    reply.new(chat).run
  end
end
