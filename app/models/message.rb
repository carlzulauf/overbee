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
  # A compaction's, when it isn't the chat's own model (see Chat#compaction_summarizer)
  belongs_to :summarizer_model, class_name: "LlmModel", optional: true
  has_many :tool_calls, -> { order(:id) }, dependent: :destroy, inverse_of: :message

  validates :role, inclusion: {in: ROLES}

  after_save :index_search, if: -> { saved_change_to_content? && !compaction? }
  after_destroy :unindex_search

  # What the model's given: what hasn't been compacted, from the last
  # compaction on
  scope :in_context, -> { where(compacted: false) }

  def user? = role == "user"
  def assistant? = role == "assistant"
  def compaction? = role == "compaction"

  # A compaction that's still being written, before the messages before it
  # are compacted. One abandoned is compacted itself (Chat#abandon_compaction!).
  def compacting?
    compaction? && !compacted? && Message.in_context.where(chat_id: chat_id, id: ...id).exists?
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

  # How much of it the model's given, in characters, to estimate its tokens
  # by (see Chat#context_estimate): its content, or a compaction's summary
  # as it's given, and its tool calls' arguments and results. Thinking
  # isn't given back.
  def context_characters
    return Compaction.context(content).length if compaction?
    content.to_s.length + tool_calls.sum { it.arguments.to_json.length + it.result.to_s.length }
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
