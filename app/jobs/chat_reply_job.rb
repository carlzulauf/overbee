# The model's reply to a chat, in Active Job's async thread pool rather than
# the request, so it goes on when the tab closes (see ChatReply). A model on
# a Claude server replies through claude (see ClaudeReply), and so does a
# compaction whose summary a Claude model is to write, whatever the chat's
# model (see Chat#reply_model).
class ChatReplyJob < ApplicationJob
  def perform(chat_id)
    chat = Chat.find_by(id: chat_id) or return
    model = chat.reply_model
    claude = model ? model.model_server.claude? : chat.claude?
    (claude ? ClaudeReply : ChatReply).new(chat).run
    chat.send_queued!
    AgentReport.deliver_if_due(chat)
    ChatNotification.deliver_if_due(chat)
  end
end
