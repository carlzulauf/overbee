# A chat with rbbot, in a project: its messages, the tools the model called
# in them, and the scripts those ran. The model's reply runs in a
# ChatReplyJob (see ChatReply), which keeps status up to date:
#
# - idle: nothing's happening, and a message can be sent
# - generating: a reply is streaming, or its tools are running
# - waiting: a tool call waits on my approval (see ToolCall)
# - interrupted: overbee restarted, or Stop was pressed, during a reply
# - failed: the model couldn't be asked, and error says why
#
# The model is chosen per chat. Its name is kept on the chat too, since
# deleting a server deletes its models, which leaves llm_model nil.
class Chat < ApplicationRecord
  STATUSES = %w(idle generating waiting interrupted failed)
  TITLE_LENGTH = 80

  belongs_to :project
  belongs_to :llm_model, optional: true
  has_many :messages, -> { order(:id) }, dependent: :destroy, inverse_of: :chat
  has_many :tool_calls, through: :messages
  has_many :scripts, -> { order(:id) }, dependent: :nullify

  validates :status, inclusion: { in: STATUSES }

  before_save :name_model, if: :llm_model_id_changed?
  after_update_commit :broadcast_item

  scope :active, -> { where(archived_at: nil) }
  scope :archived, -> { where.not(archived_at: nil) }
  scope :recent, -> { order(Arel.sql("coalesce(chats.last_message_at, chats.created_at) DESC"), id: :desc) }

  # Messages of a project's chats matching query, archived chats' included,
  # best first, each with a snippet of where it matched, as Script.search
  # matches: every word as a prefix, quoted past FTS5's own syntax.
  def self.search(project, query, mark: Message::MARK, words: 16)
    match = Script.fts_query(query) or return Message.none
    snippet = sanitize_sql_array([ "snippet(messages_search, 0, ?, ?, '…', ?)", *mark, words ])
    Message.select("messages.*", "#{snippet} AS snippet", "bm25(messages_search) AS rank")
      .joins("JOIN messages_search ON messages_search.rowid = messages.id")
      .joins(:chat).where(chats: { project_id: project.id })
      .where("messages_search MATCH ?", match)
      .includes(:chat)
      .reorder(Arel.sql("bm25(messages_search)"))
  end

  # A model's replies stop with overbee. On boot, a reply that was going is
  # marked interrupted, and so are its message and any script it was running.
  def self.interrupt_unfinished!
    where(status: "generating").find_each { |chat| chat.interrupt!("overbee restarted before it finished.") }
    Script.where(status: "running").update_all(status: "stopped", note: "overbee restarted while it ran", updated_at: Time.current)
  end

  # What a new chat starts with: the last chat's model, if it can still be
  # picked, or else the first that can
  def self.last_model
    where.not(llm_model_id: nil).order(updated_at: :desc).first&.usable_model || LlmModel.pickable.first
  end

  def archived? = archived_at.present?
  def busy? = status.in?(%w(generating waiting))

  # Each of these projects' chats' state, for the dashboard's markers:
  # waiting if one waits on me, or else generating, by project id
  def self.busy_by_project(project_ids)
    active.where(project_id: project_ids, status: %w(generating waiting)).distinct.pluck(:project_id, :status)
      .group_by(&:first).transform_values { |pairs| pairs.map(&:last).include?("waiting") ? "waiting" : "generating" }
  end

  # The model's last reply with figures, which the chat shows near its input
  def last_reply
    messages.where(role: "assistant").where.not(output_tokens: nil).last
  end

  # The model's rate over the chat, in tokens a second
  def average_rate
    messages.where(role: "assistant").average(:tokens_per_second)&.to_f
  end

  # The tool calls waiting on my approval
  def waiting_tool_calls
    tool_calls.where(status: "waiting")
  end

  # The chat's model, if it can still be used
  def usable_model
    llm_model if llm_model&.pickable?
  end

  def title_or_default
    title.presence || "New chat"
  end

  # Adds my message and starts the model's reply. Tool calls still waiting
  # on an approval are rejected, since I've said something else instead.
  def ask!(content)
    message = transaction do
      close_open_tool_calls("I sent a message instead of answering.")
      self.title ||= content.squish.truncate(TITLE_LENGTH)
      update!(status: "generating", error: nil, last_message_at: Time.current)
      messages.create!(role: "user", content: content)
    end
    project.touch_access!
    message.broadcast_append
    broadcast_status
    ChatReplyJob.perform_later(id)
    message
  end

  # Records my decision on a tool call that waits for it, and carries the
  # reply on once nothing else waits. Each is a single UPDATE on what's in
  # the database, so a second click, or a second tab, can't answer a call
  # twice or start a second reply.
  def decide!(tool_call, decision, reason = nil)
    decided = ToolCall.where(id: tool_call.id, status: "waiting", decision: nil)
      .update_all(decision: decision, reason: reason.presence, updated_at: Time.current)
    return false if decided.zero?
    tool_call.reload.message.broadcast_replace
    resume! if waiting_tool_calls.where(decision: nil).none?
    true
  end

  def resume!
    resumed = Chat.where(id: id, status: "waiting").update_all(status: "generating", error: nil, updated_at: Time.current)
    return if resumed.zero?
    reload
    replace_item
    broadcast_status
    ChatReplyJob.perform_later(id)
  end

  # Stops the reply that's running, or one waiting on an approval, or one
  # whose job never started
  def stop!
    return if ChatReply.stop(id)
    case status
    when "waiting"
      transaction do
        close_open_tool_calls("Stopped before it ran.")
        update!(status: "idle")
      end
    when "generating" then interrupt!("Stopped.")
    else return
    end
    messages.last&.broadcast_replace
    broadcast_status
  end

  # The reply stopped part way: its last message was cut short, unless it
  # had finished and asked for tools that had all run
  def interrupt!(note = "Interrupted before it finished.")
    transaction do
      last = messages.last
      if last&.role == "assistant" && (last.tool_calls.none? || last.tool_calls.any?(&:open?))
        last.update!(interrupted: true)
      end
      close_open_tool_calls(note)
      update!(status: "interrupted")
    end
  end

  def archive! = update!(archived_at: Time.current)
  def unarchive! = update!(archived_at: nil)

  # Gives every tool call that hasn't finished a result, so the
  # conversation can go on
  def close_open_tool_calls(result, statuses: ToolCall::OPEN)
    tool_calls.where(status: statuses).find_each do |tool_call|
      tool_call.update!(status: "stopped", result: result)
    end
  end

  # Its status, approvals and token figures, on its page
  def broadcast_status
    broadcast_replace_to self, target: ActionView::RecordIdentifier.dom_id(self, :status), partial: "chats/status", locals: { chat: self }
  end

  private

  # Its entry in the project page's sidebar: moved to the top of the active
  # chats when it's started or had a message, taken out when it's archived,
  # and otherwise replaced, for its title and state
  def broadcast_item
    stream = [ project, :chats ]
    item = ActionView::RecordIdentifier.dom_id(self, :item)
    if saved_change_to_archived_at? && archived?
      broadcast_remove_to stream, target: item
    elsif saved_change_to_archived_at? || saved_change_to_last_message_at?
      broadcast_prepend_to stream, target: ActionView::RecordIdentifier.dom_id(project, :active_chats), partial: "chats/item", locals: { chat: self }
    elsif saved_change_to_status? || saved_change_to_title?
      replace_item
    end
  end

  def replace_item
    broadcast_replace_to [ project, :chats ], target: ActionView::RecordIdentifier.dom_id(self, :item), partial: "chats/item", locals: { chat: self }
  end

  def name_model
    self.llm_model_name = llm_model&.model_id if llm_model
  end
end
