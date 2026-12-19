# Compacting a chat (see Chat#compact!): what the model's asked, to write
# a summary of the conversation that the next model can go on from, and a
# title for the chat after it (see ChatTitle), and how that summary's given
# to the model in place of the conversation.
module Compaction
  # What I type to compact the chat: /compact, and anything after it, which
  # the summary's to keep in mind
  COMMAND = /\A\/compact(?:\s+(.*))?\z/m

  PROMPT = <<~TEXT.freeze
    The conversation so far is about to be compacted: everything above will be replaced by a summary that you write now, and that summary is all the next model will have of it, along with its usual instructions and tools. It will pick up from there with my next message.

    Don't call any tools. Reply with the summary alone, with no preamble, in Markdown, under these headings:

    1. Requests and intent: everything I've asked for in this conversation, and why, in enough detail that nothing needs to be asked again. Quote my own words where they matter.
    2. Decisions and constraints: what's been decided, agreed or ruled out, conventions to follow, and any preferences I've given.
    3. Files and code: each file read, created or changed, by its path, with what was done to it and why it matters. Include short code snippets where the exact code is needed to go on.
    4. Commands and findings: what was run or looked up, and what came of it that's still relevant.
    5. Errors and fixes: what went wrong, and how it was fixed or what's been tried.
    6. Current state: where the work stands now, what's done and verified, and anything left half done.
    7. Next steps: what was being worked on just now, and what's still to do, in order. Only what I've asked for, or what follows directly from it.

    Be complete about specifics, such as names, paths, values and error messages, and brief about everything else. Leave out what no longer matters.

    Last, after the summary, give the whole conversation a title, for my list of chats, on a line of its own, as <title>…</title>. Start it with one emoji that suits what the conversation is about, then exactly one space character, then 3 to 8 words, in sentence case, naming the feature, file, bug, tool or topic it's for, with no quotes and no full stop at the end, as in "🐛 Fix the flaky login test". Never put the first word right against the emoji. Chats are listed by project, so don't name the project you're working in.
  TEXT

  # How a summary's written, in order: each falls back to the next (see
  # .way)
  WAYS = %i[whole records pieces].freeze

  # My message that carries a reply on once the chat's been compacted in
  # the middle of it (see Chat#compacted!), with why, and the message it
  # was replying to
  CARRY_ON = <<~TEXT.squish
    %{sent_by} The conversation was compacted while you were replying, as it %{why}, so the summary above is what you
    have of it. Carry on from where you were. First check how things stand: don't run anything again that may already
    have happened. My last message, which you were working on, was:
  TEXT
  CARRY_ON_WHY = {"mid_reply" => "neared the model's context", "overflow" => "outgrew the model's context"}.freeze
  # The triggers a reply carries on after
  CARRIES_ON = CARRY_ON_WHY.keys.freeze

  # The title after the summary, as the prompt asks for it
  TITLE = %r{\s*<title>(.*?)</title>\s*\z}m

  module_function

  # The instructions /compact was given, blank if none, or nil if content
  # isn't /compact
  def command(content)
    match = COMMAND.match(content.to_s.strip) or return
    match[1].to_s.strip
  end

  # The summary, without the title the model wrote after it, and that title
  # (see ChatTitle.clean), or nil if it didn't write one
  def split_title(content)
    content = content.to_s
    match = TITLE.match(content) or return [content, nil]
    [content[0...match.begin(0)], ChatTitle.clean(match[1])]
  end

  # What the model's asked, with my instructions for this compaction
  def prompt(instructions = nil)
    return PROMPT if instructions.blank?
    "#{PROMPT}\nMy instructions for this summary, which come first:\n\n#{instructions.strip}\n"
  end

  # CARRY_ON for a compaction of this trigger, with my last message, cut to
  # its start and end if it's long
  def carry_on(my_last_message, trigger = "mid_reply")
    why = CARRY_ON_WHY.fetch(trigger, CARRY_ON_WHY["mid_reply"])
    message = ClaudeHistory.cut(my_last_message.to_s.strip, ClaudeHistory::CONTENT_EDGE)
    "#{format(CARRY_ON, sent_by: Chat::SENT_BY_OVERBEE, why: why)}\n\n<my_last_message>\n#{message}\n</my_last_message>"
  end

  # The conversation from the records, as one message, for a summarizer it
  # doesn't fit whole: each long tool result and its arguments, and each
  # long message, cut to its start and end (see ClaudeHistory)
  def records(messages)
    ClaudeHistory.previous_conversation(messages, content_edge: ClaudeHistory::CONTENT_EDGE).to_s
  end

  # How a summarizer's to be given the conversation, and why, for the log:
  # whole, as the model has it, when the estimate fits it (see
  # LlmModel#fits?); or else from the records, when they fit; or else in
  # pieces (see Pieces). Each falls back to the next on an overflow.
  def way(model, estimate:, records:)
    return [:whole, "the conversation, about #{estimate} tokens, fits #{model.label}"] if model.fits?(estimate)
    tokens = LlmModel.estimate_tokens(records.length + PROMPT.length)
    return [:records, "the conversation, about #{estimate} tokens, is too big for #{model.label}, but its records, about #{tokens}, fit"] if model.fits?(tokens)
    [:pieces, "even the conversation's records, about #{tokens} tokens, are too big for #{model.label}"]
  end

  # The summary, as the model's given it from then on, in place of what it
  # summarizes
  def context(summary)
    <<~TEXT.strip
      The conversation before this point was compacted. This is a summary of it, written by the model that had it, to go on from:

      <compacted_context>
      #{summary.to_s.strip}
      </compacted_context>
    TEXT
  end
end
