# The chat's Notify when done switch, in its ⋮ menu, saved as it's
# toggled: once the model's done, and idle, a notification says so (see
# ChatNotification). In a browser, switching it on asks for permission to
# show them, and says when they're blocked (notify_toggle_controller.js).
# Replaced whole as it's switched, in any tab (Chat#broadcast_notify_item).
class ChatNotifyItemComponent < ApplicationComponent
  def self.target(chat) = dom_id(chat, :notify_item)

  def initialize(chat:)
    @chat = chat
  end

  def chat_path = polymorphic_path([@chat.project.host, @chat.project, @chat])
end
