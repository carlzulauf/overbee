# A message waiting for the reply to end, as mine look but faded, with a
# button to cancel it. Appended and removed as it's queued and sent
# (QueuedMessage#broadcast_queued). A draft's messages wait this way too,
# until it's started, each with a button to remove it.
class QueuedMessageComponent < ApplicationComponent
  def initialize(queued_message:)
    @queued_message = queued_message
  end

  def draft? = @queued_message.chat.draft?

  def cancel_label = draft? ? "Remove from the draft" : "Cancel"

  def cancel_path
    chat = @queued_message.chat
    host_project_chat_queued_message_path(chat.project.host, chat.project, chat, @queued_message)
  end
end
