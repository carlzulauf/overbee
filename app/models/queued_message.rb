# A message I've sent while the model was replying, which waits below the
# chat until the reply's done, when every one queued is sent together as
# my next message (see Chat#send_queued!). Until then it can be cancelled.
class QueuedMessage < ApplicationRecord
  belongs_to :chat

  validates :content, presence: true

  after_create_commit :broadcast_queued
  after_destroy_commit :broadcast_unqueued

  private

  def broadcast_queued
    broadcast_append_to chat, target: ActionView::RecordIdentifier.dom_id(chat, :queued), partial: "queued_messages/queued_message", locals: { queued_message: self }
  end

  def broadcast_unqueued
    broadcast_remove_to chat
  end
end
