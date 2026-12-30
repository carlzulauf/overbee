# A chat in the sidebar, marked while the model works on it or waits on me,
# with a clock before its title while it waits to be woken (ChatWait),
# and the current one active. Prepended, replaced and removed as the chat
# changes (Chat#broadcast_item), which knows nothing of which is current
# or where it goes: the sidebar's controller marks that
# (data-sidebar-current-value), and moves it to its place.
class ChatItemComponent < ApplicationComponent
  with_collection_parameter :chat

  def self.target(chat) = dom_id(chat, :item)

  def initialize(chat:, current: nil)
    @chat, @current = chat, current
  end

  def path = host_project_chat_path(@chat.project.host, @chat.project, @chat)

  # For the sidebar's controller to keep the active chats in their order
  # (Chat.sidebar_order): blank for none
  def epoch_ms(time) = time && (time.to_r * 1000).to_i

  # Before its title, while the model's waiting to be woken (ChatWait)
  def wait_marker
    return unless @chat.waiting_on_wait?
    tag.span(icon(:clock, class: "size-3.5"), class: "shrink-0 text-info", title: "Waiting to be woken", aria: {label: "Waiting"})
  end

  def marker
    return tag.span("Draft", class: "badge badge-xs badge-ghost shrink-0", title: "A draft, not sent to a model yet") if @chat.draft?
    case @chat.status
    when "generating" then tag.span(class: "loading loading-dots loading-xs shrink-0 text-info", aria: {label: "Working"})
    when "waiting" then tag.span("?", class: "badge badge-xs badge-warning shrink-0", title: "Waiting for your approval")
    when "failed" then tag.span(class: "status status-error shrink-0", title: "Failed")
    end
  end
end
