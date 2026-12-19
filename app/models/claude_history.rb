# A chat's messages as text, for a Claude session that wasn't there for
# them: the whole conversation before my message, for a new session, as
# <previous_conversation>, or what's been said since a session was last in
# use, for one that's resumed, as <conversation_since>. Either goes before
# my message, in the user message claude's given, since a session can only
# be given what it's told, not calls it didn't make.
#
# Each message is a <message> with its role, and each of its tool calls a
# <tool_call> with the tool's name as Claude Code offers it to the model
# (mcp__rbbot__execute_ruby), its arguments as JSON, and its result. A bare
# name, such as the records keep, is one the model copies, and Claude Code
# has no tool by it (see ClaudeReply#tool_use).
# Thinking is left out, as RubyLLM leaves it out of a rebuilt conversation.
# A compaction is its summary, in <compacted_context>, as RubyLLM gives it.
# A long result, or long arguments, keeps only its start and end, saying how
# much was cut, since a file read whole once needn't fill the context again.
# A compaction from the records (see Compaction) cuts long messages too,
# with a larger edge (content_edge).
class ClaudeHistory
  # How much of a long text's start, and of its end, is kept
  EDGE = 2_000
  # ...and of a long message's, in a compaction from the records
  CONTENT_EDGE = 8_000

  LEADS = {
    "previous_conversation" => "The conversation so far, carried over from another model or session:",
    "conversation_since" => "The conversation since you last replied in this session, carried over from another model:",
    "conversation_continued" => "The conversation that came after that summary:"
  }.freeze

  def self.previous_conversation(messages, content_edge: nil) = new(messages, content_edge:).block("previous_conversation")
  def self.conversation_since(messages) = new(messages).block("conversation_since")

  # A block of messages' texts, as #block gives them, for a conversation
  # given in pieces (see Compaction::Pieces)
  def self.wrap(tag, texts) = "#{LEADS.fetch(tag)}\n\n<#{tag}>\n#{texts.join("\n\n")}\n</#{tag}>"

  # A text's start and end, edge long each, saying how much was cut between
  def self.cut(text, edge = EDGE)
    return text if text.length <= edge * 2
    "#{text[0, edge]}\n[… #{text.length - edge * 2} characters cut …]\n#{text[-edge..]}"
  end

  def initialize(messages, content_edge: nil)
    @messages = messages.reject { |message| message.assistant? && message.content.blank? && message.tool_calls.empty? }
    @content_edge = content_edge
  end

  # Each message's text, as the block has it
  def texts = @messages.map { |message| message_text(message) }

  # The block, after a sentence that says what it is, or nil when there's
  # nothing to give
  def block(tag)
    return if @messages.empty?
    self.class.wrap(tag, texts)
  end

  private

  def message_text(message)
    return Compaction.context(message.content) if message.compaction?
    content = message.content.to_s.strip
    content = self.class.cut(content, @content_edge) if @content_edge
    parts = [content.presence, *message.tool_calls.map { |call| tool_call_text(call) }].compact
    attributes = %(role="#{message.role}")
    attributes += %( interrupted="true") if message.interrupted?
    "<message #{attributes}>\n#{parts.join("\n")}\n</message>"
  end

  def tool_call_text(call)
    result = call.result.nil? ? "(none: it didn't finish)" : cut(call.result.strip)
    <<~TEXT.chomp
      <tool_call name="#{ClaudeReply::TOOL_PREFIX}#{call.name}">
      <arguments>#{cut(call.arguments.to_json)}</arguments>
      <result>
      #{result}
      </result>
      </tool_call>
    TEXT
  end

  def cut(text) = self.class.cut(text)
end
