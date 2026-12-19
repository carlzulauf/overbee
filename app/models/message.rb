# A message in a chat: mine (user), or the model's (assistant), with the
# tools it called. A tool's result is kept on its ToolCall, which is where
# the conversation sent to the model gets it from.
#
# An assistant message keeps what its reply cost and how fast it came: the
# request's prompt and reply tokens (from the provider's usage, or else the
# streamed chunks counted), the rate from the first streamed token to the
# last, so the prompt's processing doesn't count, and the context then
# (prompt plus reply) against the model's length. A Claude reply's last
# message keeps what the reply would have cost on the API, in US dollars
# (api_cost_usd), which isn't shown: it's for what the subscription saves.
#
# A compaction is where the chat was compacted (see Chat#compact!): its
# content is the model's summary of the conversation before it, which the
# model's given in place of those messages, compacted, from then on. I see
# where it happened in the chat, but its summary only when I ask.
#
# A model server may compact the conversation itself, as Claude Code does
# when the context nears its window, which is recorded as a compaction too
# (see Chat#server_compacted!), with compaction_details saying so:
#
#   "by"          who compacted it, as "Claude Code"
#   "trigger"     "auto", as the context neared the window, or "manual"
#   "pre_tokens"  the context's tokens before, and "post_tokens" after
#
# Such a summary may keep the most recent messages verbatim after it, which
# stay in context though they're before it, so the model's given a chat's
# compaction first (see in_context_order). claude_uuid is the uuid of the
# entry in Claude Code's transcript that a message started at, by which
# those messages are found.
#
# messages_search, an FTS5 table, indexes content by row id, kept in step
# by callbacks as Script's is. A compaction's summary isn't indexed: only
# what was said is searched, compacted or not.
class Message < ApplicationRecord
  ROLES = %w[user assistant compaction]
  # Snippet markers, as Markdown bold, which the chat renders
  MARK = ["**", "**"]
  # Past this share of the model's length, the context is a warning
  CONTEXT_WARNING = 0.8

  belongs_to :chat
  has_many :tool_calls, -> { order(:id) }, dependent: :destroy, inverse_of: :message

  validates :role, inclusion: {in: ROLES}

  after_save :index_search, if: -> { saved_change_to_content? && !compaction? }
  after_destroy :unindex_search

  # What the model's given: what hasn't been compacted, from the last
  # compaction on
  scope :in_context, -> { where(compacted: false) }
  # In the order the model's given them: the compaction first, as what's
  # after it goes on from it, then the rest as they came. Only one is ever
  # in context, and only a server's has messages before it that are.
  scope :in_context_order, -> { reorder(Arel.sql("CASE messages.role WHEN 'compaction' THEN 0 ELSE 1 END"), :id) }

  def user? = role == "user"
  def assistant? = role == "assistant"
  def compaction? = role == "compaction"
  def server_compaction? = compaction? && compaction_details.present?

  # A compaction that's still being written, before the messages before it
  # are compacted. One abandoned is compacted itself (Chat#abandon_compaction!).
  # A server's is written once it's recorded, and may keep messages before it.
  def compacting?
    compaction? && !server_compaction? && !compacted? && Message.in_context.where(chat_id: chat_id, id: ...id).exists?
  end

  # Who compacted the chat, when a server did, and how, as
  # "Claude Code automatically, at 367k tokens"
  def compacted_by
    return unless server_compaction?
    details = compaction_details
    tokens = ", at #{LlmModel.short_tokens(details["pre_tokens"])} tokens" if details["pre_tokens"].is_a?(Integer)
    "#{details["by"].presence || "the model server"}#{" automatically" if details["trigger"] == "auto"}#{tokens}"
  end

  # The share of the model's context the conversation took, or nil
  def context_share
    context_tokens.to_f / context_length if context_tokens && context_length&.positive?
  end

  def context_warning?
    context_share.to_f > CONTEXT_WARNING
  end

  # The reply's rate and context as the chat shows them, as
  # "41 tok/s · 12k / 128k", or nil before there are any
  def stats
    rate = "#{tokens_per_second.round} tok/s" if tokens_per_second
    context = [context_tokens, context_length].compact.map { |count| LlmModel.short_tokens(count) }.join(" / ") if context_tokens
    [rate, context].compact.join(" · ").presence
  end

  # The message as RubyLLM takes it, followed by its tool calls' results. A
  # compaction's summary is given as mine, in place of the conversation.
  def to_llm
    return [RubyLLM::Message.new(role: :user, content: Compaction.context(content))] if compaction?
    calls = tool_calls.to_h { |call| [call.call_id, RubyLLM::ToolCall.new(id: call.call_id, name: call.name, arguments: call.arguments)] }
    [RubyLLM::Message.new(role: role.to_sym, content: content, tool_calls: calls.presence)] +
      tool_calls.select(&:result).map { |call| RubyLLM::Message.new(role: :tool, content: call.result, tool_call_id: call.call_id) }
  end

  # Its tool calls change without it, and are rendered with it
  def broadcast_version
    [super, *tool_calls.map(&:broadcast_version)].compact.max
  end

  # To the page, and as JSON to the CLI (ChatChannel)
  def broadcast_append
    broadcast_append_to chat, target: ActionView::RecordIdentifier.dom_id(chat, :messages), renderable: MessageComponent.new(message: self)
    broadcast_json
  end

  def broadcast_replace
    broadcast_replace_to chat, target: self, renderable: MessageComponent.new(message: self)
    broadcast_json
  end

  def broadcast_json
    ChatChannel.broadcast_to(chat, ChatPayload.message_event(self))
  end

  private

  # In the save's own connection, with_connection rather than connection,
  # which would keep it leased to the thread after the save: a reply's
  # threads save messages, and would hold connections for as long as they
  # live, a reply waiting on me for hours included
  def index_search
    self.class.with_connection do |connection|
      connection.exec_delete("DELETE FROM messages_search WHERE rowid = ?", "Message Unindex", [id])
      connection.exec_insert("INSERT INTO messages_search (rowid, content) VALUES (?, ?)", "Message Index", [id, content])
    end
  end

  def unindex_search
    self.class.with_connection { |connection| connection.exec_delete("DELETE FROM messages_search WHERE rowid = ?", "Message Unindex", [id]) }
  end
end
