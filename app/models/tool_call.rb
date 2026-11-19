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
  def pending? = status == "pending"
  def waiting? = status == "waiting"
  def running? = status == "running"

  # The script it ran, for execute_ruby: the last, since a call that waited
  # on approval runs again from the top once answered
  def script
    scripts.select { |script| script.tool == name }.last
  end

  # Itself while its script runs, with the output so far, which isn't saved
  # until the script ends
  def broadcast_live_output(output)
    broadcast_replace_to message.chat, target: self, partial: "tool_calls/tool_call", locals: { tool_call: self, live_output: output }
    ChatChannel.broadcast_to(message.chat, ChatPayload.output_event(self, output))
  end
end
