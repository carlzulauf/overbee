# Sends a chat to another overbee (see ChatDestination), which can take a
# while when it's added with a runner, and shows how it went in the chat's
# Send popover, where its destination's row is replaced
class ChatSendJob < ApplicationJob
  def perform(chat_id, host_name, port)
    chat = Chat.find_by(id: chat_id) or return
    key = ChatSendsController.row_key(host_name, port)
    host = Host.enabled.find_by(name: host_name)
    destination = host && ChatDestination.find(host, port)
    return failed(chat, key, "There's no overbee there now.") unless destination
    sent = destination.send!(chat)
    Rails.logger.info "[overbee] chat sent chat=#{chat.id} to=#{key} as=#{sent["slug"]}"
    show(chat, key, destination:, state: :sent, sent:)
  rescue ChatDestination::Error => e
    failed(chat, key, e.message, destination)
  end

  private

  def failed(chat, key, message, destination = nil)
    Rails.logger.warn "[overbee] chat #{chat.id} couldn't be sent to #{key}: #{message}"
    show(chat, key, destination:, state: :failed, message:)
  end

  def show(chat, key, **row)
    Turbo::StreamsChannel.broadcast_replace_to [chat, :sends], target: ChatSendDestinationComponent.target(key),
      renderable: ChatSendDestinationComponent.new(chat:, key:, **row)
  end
end
