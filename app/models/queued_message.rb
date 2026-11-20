# A message I've sent while the model was replying, which waits below the
# chat until the model can take it: the reply gives it to the model after
# the round of tool calls that's running, or once it's answered (see
# Chat#steer!). One still queued when the reply ends, as one that waits on
# me or stopped does, is sent with my next message, or on its own (see
# Chat#send_queued!). Until it's taken it can be cancelled. The page gets it
# as HTML, and the CLI the whole queue as JSON (ChatChannel).
class QueuedMessage < ApplicationRecord
  belongs_to :chat

  validates :content, presence: true

  after_create_commit :broadcast_queued
  after_destroy_commit :broadcast_unqueued

  # Takes it out of the queue, as it's sent, saying whether it was still
  # there. A single DELETE, so a cancel, or another reply, taking it at the
  # same moment gets it once between them.
  def take!
    return false unless QueuedMessage.where(id: id).delete_all == 1
    ActiveRecord.after_all_transactions_commit { broadcast_unqueued }
    true
  end

  private

  def broadcast_queued
    broadcast_append_to chat, target: ActionView::RecordIdentifier.dom_id(chat, :queued), partial: "queued_messages/queued_message", locals: { queued_message: self }
    broadcast_queue_json
  end

  def broadcast_unqueued
    broadcast_remove_to chat
    broadcast_queue_json
  end

  def broadcast_queue_json
    ChatChannel.broadcast_to(chat, ChatPayload.queued_event(chat))
  end
end
