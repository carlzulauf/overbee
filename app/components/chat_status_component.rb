# What a chat's doing, and the last reply's figures, once there's one: its
# rate (the chat's average in the tooltip) and the context it took, warning
# colored past 80%. A Claude chat's subscription's usage windows come after,
# each warning colored past 80% too. Replaced whole as the chat changes
# (Chat#broadcast_status).
class ChatStatusComponent < ApplicationComponent
  def self.target(chat) = dom_id(chat, :status)

  def initialize(chat:)
    @chat = chat
  end

  def last_reply
    return @last_reply if defined?(@last_reply)
    @last_reply = @chat.last_reply
  end

  def stats? = last_reply&.stats.present?

  def rate
    "#{last_reply.tokens_per_second.round} tok/s" if last_reply.tokens_per_second
  end

  def context
    return unless last_reply.context_tokens
    [last_reply.context_tokens, last_reply.context_length].compact.map { LlmModel.short_tokens(it) }.join(" / ")
  end

  # What the context figure is, and when the chat's compacted by itself
  def context_title
    threshold = @chat.auto_compact_threshold
    ["Context: the last request and its reply, of the model's length", ("compacts at #{LlmModel.short_tokens(threshold)}" if threshold)].compact.join("; ")
  end

  def average_tip
    average = @chat.average_rate
    "Average #{average.round} tok/s over the chat" if average
  end

  # The Claude subscription's usage windows the line has room for
  def limits
    @limits ||= if @chat.claude?
      @chat.llm_model.model_server.usage_windows.select { it.name.in?(ModelServer::USAGE_WINDOWS.keys) }
    else
      []
    end
  end

  def limit_title(window)
    "Claude's #{window.name.tr("_", "-")} usage window, which resets #{window.resets_in_words}"
  end

  def emphasis(warning) = warning ? "text-warning font-semibold" : "opacity-70"

  def separator = tag.span(" · ", class: "opacity-70")
end
