# A chat's title, written by the summarizer model the Models page picks
# (LlmModel.summarizer) from the whole chat: every message of mine and the
# model's, with their thinking and tool calls left out, and compactions'
# summaries too, since what they summarize is there. It starts with an
# emoji for what the chat's about, which marks it as written by a model
# rather than cut from my first message.
#
# A chat too long for the summarizer's context keeps its first message and
# as many of its last as fit, with how many were left out between them.
#
# Titles are written after my first message, at /compact (whose model
# writes one with its summary, see Compaction), and when I ask, from the
# chat's ⋮ menu (see Chat#retitle!).
class ChatTitle
  class Error < StandardError; end

  SYSTEM_PROMPT = "You write short titles for conversations, to list them by."

  PROMPT = <<~TEXT.freeze
    Write a title for the conversation above, between me and rbbot, an assistant that works on a computer for me. It goes in a list of my chats, where I'll look for this one later, so make it about what the conversation is for: name the feature, file, bug, tool or topic, rather than saying something like "Help with code".

    The list is of one project's chats, %{project}'s, so don't name the project, or say it's about a project: every chat there is.

    Start the title with one emoji that suits what the conversation is about, then exactly one space character, then 3 to 8 words in sentence case, with no quotes and no full stop at the end, as in "🐛 Fix the flaky login test". Never put the first word right against the emoji. Reply with the title alone, on one line, with nothing before or after it.
  TEXT

  # The context assumed of a model that hasn't said, in tokens
  DEFAULT_CONTEXT = 32_768
  # Characters to a token, for fitting a transcript to a context, guessed low
  CHARACTERS_PER_TOKEN = 3
  # Tokens left for the prompt and the title
  RESERVED_TOKENS = 1_000

  attr_reader :chat, :model

  # The title the summarizer writes for the chat, or nil when there's no
  # summarizer, or nothing to summarize. Raises Error if it can't be asked.
  def self.generate(chat, model = LlmModel.summarizer)
    new(chat, model).generate if model
  end

  # A title as a model wrote it, on one line, without its thinking, a
  # "Title:" before it, quotes or Markdown around it, or a full stop after,
  # and with a space after its emoji, which models sometimes leave out
  def self.clean(text)
    text = text.to_s.gsub(%r{<think>.*?</think>}m, "").strip
    line = text.lines.map(&:strip).find(&:present?).to_s
    line = line.sub(/\A(\#+|\*\*)\s*/, "").sub(/\A\**title\**\s*:\s*/i, "")
    line = line.gsub(/\A["'`*_]+|["'`*_]+\z/, "").delete_suffix(".").squish
    space_after_emoji(line).truncate(Chat::TITLE_LENGTH).presence
  end

  # The line with a space between a leading emoji (the whole of it, skin
  # tones and joined ones included) and what follows
  def self.space_after_emoji(line)
    emoji = line.grapheme_clusters.first
    return line unless emoji&.match?(/\p{Extended_Pictographic}|\p{Regional_Indicator}/)
    rest = line.delete_prefix(emoji)
    rest.match?(/\A\S/) ? "#{emoji} #{rest}" : line
  end

  def initialize(chat, model)
    @chat, @model = chat, model
  end

  def generate
    return if entries.empty?
    self.class.clean(ask(prompt))
  rescue ClaudeCli::Error, RubyLLM::Error, Faraday::Error, ArgumentError => e
    raise Error, "#{model.display_name} couldn't write a title: #{e.message}"
  end

  # The conversation, then what's asked of it
  def prompt
    "<conversation>\n#{transcript}\n</conversation>\n\n#{format(PROMPT, project: chat.project.name)}"
  end

  def transcript
    kept = fit(entries)
    left_out = entries.size - kept.size
    kept = kept.dup.insert(1, "[#{left_out} messages left out here]") if left_out.positive?
    kept.join("\n\n")
  end

  private

  # Each message as it's put to the model, mine and its, in order
  def entries
    @entries ||= chat.messages.where(role: %w[user assistant]).where.not(content: [nil, ""]).pluck(:role, :content).map do |role, content|
      tag = (role == "user") ? "me" : "rbbot"
      "<#{tag}>\n#{content.strip}\n</#{tag}>"
    end
  end

  # The first entry, cut to fit if it must, and as many of the last as fit
  # after it
  def fit(all)
    budget = ((model.effective_context_length || DEFAULT_CONTEXT) - RESERVED_TOKENS) * CHARACTERS_PER_TOKEN
    return all if all.sum(&:size) <= budget
    first = all.first.truncate(budget / 2)
    room = budget - first.size
    last = all.drop(1).reverse.take_while { (room -= it.size) >= 0 }.reverse
    [first, *last]
  end

  def ask(text)
    if model.model_server.claude?
      ClaudeCli.ask(model.model_server.config_dir, model: model.model_id, prompt: text, system_prompt: SYSTEM_PROMPT)
    else
      ChatReply.client(model).with_instructions(SYSTEM_PROMPT).ask(text).content.to_s
    end
  end
end
