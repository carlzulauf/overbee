# The part of a chat's history its page shows, as a long chat's whole
# history is slow to render and send. The page opens with the last PAGE
# messages, and loads PAGE more each time I scroll to the top of them
# (before:). A link to a message or tool call (at:, its DOM id, as a search
# result gives it) opens with everything from that message on, so the
# messages broadcast after it carry on from where it ends.
class ChatHistory
  # About five screens of history, 1501px tall at 1440px wide: what the
  # chats in production long enough to fill them took on average (56.5;
  # median 55, p90 74), with their tool calls and thinking folded
  PAGE = 56

  # A message's or tool call's DOM id, and its record's
  AT = /\A(message|tool_call)_(\d+)\z/

  def initialize(chat, before: nil, at: nil)
    @chat = chat
    @before = before.presence&.to_i
    @at = at.to_s
  end

  attr_reader :chat

  def messages
    @messages ||= window.includes(tool_calls: :scripts).to_a
  end

  # Whether there's more before the first shown, for the page to load
  def older?
    return @older if defined?(@older)
    @older = messages.any? && chat.messages.where(id: ...messages.first.id).exists?
  end

  # Where the page loads the PAGE before what's shown
  def older_cursor = messages.first&.id

  private

  def window
    if @before then last_page(chat.messages.where(id: ...@before))
    elsif (from = at_message_id) then from_message(from)
    else last_page(chat.messages)
    end
  end

  def last_page(scope)
    chat.messages.where(id: scope.reorder(id: :desc).limit(PAGE).select(:id))
  end

  # From the message to the end, but never less than the last PAGE
  def from_message(id)
    start = chat.messages.reorder(id: :desc).offset(PAGE - 1).pick(:id)
    start ? chat.messages.where(id: [id, start].min..) : chat.messages
  end

  # The message the link's DOM id names, or the tool call's message, if
  # it's in this chat
  def at_message_id
    kind, id = AT.match(@at)&.captures
    case kind
    when "message" then chat.messages.where(id:).pick(:id)
    when "tool_call" then chat.tool_calls.where(id:).pick(:message_id)
    end
  end
end
