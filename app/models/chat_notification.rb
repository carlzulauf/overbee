# A notification that a chat's model is done, for a chat that has Notify
# when done on, in its ⋮ menu: its turn is over, nothing's queued after it,
# and it hasn't set a wait to be woken by, so it'll do nothing more until I
# send it something, and none of its agents (child chats) are working, as
# their reports will wake it. Or its reply failed, which needs me too. Not one that
# was interrupted, by Stop, which I pressed, or a restart, which carries on.
# It's shown even while I'm looking at the chat.
#
# It's a Turbo Stream action, notify (app/javascript/notifications.js), on
# the notifications stream every signed-in page has. A browser shows it as
# a system notification, from one of its tabs; the desktop app's tab strip
# hands it to the shell (desktop/main.js), which shows it natively, once
# whatever its windows. A click on it opens the chat.
class ChatNotification
  STREAM = :notifications
  EXCERPT_LENGTH = 140

  def self.deliver_if_due(chat)
    notification = new(chat.reload)
    notification.deliver if notification.due?
  end

  # One as a chat would send, to try out (the Notifications preview), which
  # opens url when it's clicked
  def self.deliver_sample(url)
    Turbo::StreamsChannel.broadcast_action_to(STREAM, action: :notify, target: nil, attributes: {
      "data-id": SecureRandom.uuid, "data-tag": "sample", "data-title": "Add notifications when a chat's done",
      "data-body": "Done in overbee: Notifications are in, on both the desktop app and the web, for each chat that has Notify when done on in its ⋮ menu.",
      "data-url": url
    })
  end

  def initialize(chat)
    @chat = chat
  end

  def due?
    return false unless @chat.notify_when_done? && !@chat.archived?
    failed? || (@chat.status == "idle" && @chat.pending_wait.nil? && !@chat.queued_messages.exists? && !@chat.busy_children.exists?)
  end

  def failed? = @chat.status == "failed"

  def deliver
    Turbo::StreamsChannel.broadcast_action_to(STREAM, action: :notify, target: nil, attributes: attributes)
  end

  def attributes
    {
      "data-id": SecureRandom.uuid,
      "data-tag": "chat-#{@chat.id}",
      "data-title": title,
      "data-body": body,
      "data-url": path
    }
  end

  def title = @chat.title.presence || "Chat"

  # Which project, and the start of what the model said last, or why it failed
  def body
    return ["Failed in #{@chat.project.name}", @chat.error.to_s.squish.truncate(EXCERPT_LENGTH)].compact_blank.join(": ") if failed?
    ["Done in #{@chat.project.name}", excerpt].compact_blank.join(": ")
  end

  def path
    Rails.application.routes.url_helpers.polymorphic_path([@chat.project.host, @chat.project, @chat])
  end

  private

  def excerpt
    last = @chat.messages.where(role: "assistant").where.not(content: [nil, ""]).last
    last&.content.to_s.gsub(/[`*_#>]/, "").squish.truncate(EXCERPT_LENGTH)
  end
end
