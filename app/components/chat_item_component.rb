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

  # Its agents (child chats), nested in it, unless it's archived, when
  # they're archived too, or listed on their own (see Chat#top_level)
  def children
    return [] if @chat.archived? || @chat.child?
    @chat.active_children.to_a
  end

  # A child shown on its own rather than nested, as in the archive, says
  # whose agent it is
  def parent_line
    return if !@chat.child? || @chat.parent.nil?
    return if @chat.nested? && !@chat.archived?
    tag.span("↳ #{@chat.parent.title_or_default.truncate(50)}", class: "truncate text-xs opacity-60", title: "An agent of this chat")
  end

  # Before an agent's title, while it waits for its parent's answer to a
  # question it asked (message_parent)
  def asking_marker
    return unless @chat.awaiting_parent?
    tag.span("⇡", class: "shrink-0 text-info", title: "Waiting for its parent's answer", aria: {label: "Asking its parent"})
  end

  # A parent's summary of its agents: how many are working, and whether one
  # waits for my approval, which is easy to miss in a nested item
  def children_marker
    working = children.count(&:busy?)
    approval = children.any? { it.status == "waiting" }
    return unless working.positive?
    tag.span(class: "flex shrink-0 items-center gap-1", title: "#{working} of its agents working") do
      safe_join([
        (tag.span("?", class: "badge badge-xs badge-warning", title: "An agent waits for your approval") if approval),
        tag.span("#{working}↳", class: "badge badge-xs badge-ghost")
      ].compact)
    end
  end

  # The newest of its own and its agents' versions, as a parent's item is
  # broadcast again as they change, for the page to drop one that's older
  # (application.js)
  def version = [@chat.broadcast_version, *children.map(&:broadcast_version)].compact.max

  # An agent's model, beside its title
  def model_name
    return unless @chat.child? && @chat.model_display_name
    tag.span(@chat.model_display_name.truncate(18), class: "shrink-0 text-xs opacity-50")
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
