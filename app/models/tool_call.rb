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
#
# Its name, arguments and result are searched with the rest of chats'
# history (see HistorySearch), but for the tools HistorySearch leaves out.
class ToolCall < ApplicationRecord
  STATUSES = %w[pending running waiting done stopped]
  OPEN = %w[pending running waiting]
  DECISIONS = %w[run reject]

  belongs_to :message
  has_one :chat, through: :message
  has_many :scripts, -> { order(:id) }, dependent: :nullify

  validates :call_id, :name, presence: true
  validates :status, inclusion: {in: STATUSES}
  validates :decision, inclusion: {in: DECISIONS}, allow_nil: true

  after_save :index_history, if: -> { indexed? && (previously_new_record? || saved_change_to_arguments? || saved_change_to_result?) }
  after_destroy -> { HistorySearch.unindex("tool", id) }, if: :indexed?

  def open? = status.in?(OPEN)
  def pending? = status == "pending"
  def waiting? = status == "waiting"
  def running? = status == "running"
  def indexed? = HistorySearch::UNINDEXED_TOOLS.exclude?(name)

  # The script it ran, for execute_ruby: the last, since a call that waited
  # on approval runs again from the top once answered
  def script
    scripts.to_a.rfind { |script| script.tool == name }
  end

  # Itself while its script runs, with the output so far, which isn't saved
  # until the script ends
  def broadcast_live_output(output)
    broadcast_replace_to message.chat, target: self, renderable: ToolCallComponent.new(tool_call: self, live_output: output)
    ChatChannel.broadcast_to(message.chat, ChatPayload.output_event(self, output))
  end

  private

  def index_history
    HistorySearch.index("tool", id, [name, arguments.to_json, result].compact_blank.join("\n"), chat_id: message.chat_id, created_at:)
  end
end
