# A tool the model called in a message, and what came of it:
#
# - pending: asked for, not run yet
# - running: running now
# - waiting: on my approval. question is what I'm asked, in Markdown, and
#   decision (run or reject, with a reason for the model) is what I answer.
# - done: it ran, or was declined, and result is what the model read
# - stopped: it never finished, and result says why
#
# The scripts it ran, and any it was refused, are its Scripts.
class ToolCall < ApplicationRecord
  STATUSES = %w(pending running waiting done stopped)
  OPEN = %w(pending running waiting)
  DECISIONS = %w(run reject)

  belongs_to :message
  has_one :chat, through: :message
  has_many :scripts, -> { order(:id) }, dependent: :nullify

  validates :call_id, :name, presence: true
  validates :status, inclusion: { in: STATUSES }
  validates :decision, inclusion: { in: DECISIONS }, allow_nil: true

  def open? = status.in?(OPEN)
  def waiting? = status == "waiting"
end
