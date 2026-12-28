# The wait the model's set (see ChatWait), above the input: when it wakes
# the model, the condition it's checking, if any, and how that's going, and
# the note the model left itself, with buttons to wake it now or cancel it.
# Empty once there's none. Replaced whole as the wait changes
# (ChatWait#broadcast).
class ChatWaitComponent < ApplicationComponent
  def self.target(chat) = dom_id(chat, :wait)

  def initialize(chat:)
    @chat = chat
    @wait = chat.pending_wait
  end

  attr_reader :chat, :wait

  def wake_at = wait.clock(wait.wake_at)

  # How the condition's checks have gone, once there's been one
  def checks
    return unless wait.condition
    return "checked every #{wait.check_every}s" if wait.checks_count.zero?
    failing = ", the last #{wait.failed_checks} failing" if wait.failed_checks.positive?
    "#{wait.checks_in_words} so far, the last at #{wait.clock(wait.last_checked_at)}#{failing}"
  end

  def wake_path = wake_host_project_chat_wait_path(chat.project.host, chat.project, chat, wait)
  def cancel_path = host_project_chat_wait_path(chat.project.host, chat.project, chat, wait)
end
