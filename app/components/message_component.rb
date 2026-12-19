# A message in a chat. Mine are bubbles on the right, as typed. The model's
# are full width and unboxed, its Markdown rendered here rather than in the
# browser, so a reply that's still streaming is never half parsed, with the
# tools it called below, where it called them.
class MessageComponent < ApplicationComponent
  def initialize(message:)
    @message = message
  end

  attr_reader :message

  # The line the composer (or the CLI's /attach) puts in my message for a
  # file I attached (see Attachments.attached_line)
  ATTACHED = /#{Attachments::ATTACHED.source}\n?/

  def content_html
    Markdown.to_html(message.content, id: dom_id(message), attachments:)
  end

  # Mine, as typed, but for the files I attached, which show as the model's
  # do (Markdown::Attached), in place of their lines, or stay as written
  # when they're gone, and URLs, which are links (Markdown::Links)
  def user_html
    content = message.content.to_s
    parts = []
    at = 0
    index = 0
    while (match = ATTACHED.match(content, at))
      parts << Markdown::Links.linkify(content[at...match.begin(0)])
      parts << attached_html(match, index)
      at = match.end(0)
      index += 1
    end
    parts << Markdown::Links.linkify(content[at..])
    safe_join(parts)
  end

  def attachments = @attachments ||= Attachments.new(message.chat.project)

  # Nothing yet but the start of a reply
  def empty?
    message.content.blank? && message.thinking.blank? && message.tool_calls.empty?
  end

  # The model's, with nothing to read but the tools it called, which goes
  # when they're hidden, thinking, figures and all, unless one waits on me
  def tools_only?
    message.assistant? && message.content.blank? && message.tool_calls.any?
  end

  def footer
    [message.llm_model_name, message.stats, ("interrupted" if message.interrupted?)].compact.join(" · ").presence
  end

  # A compaction is a line across the chat, saying where it happened, and
  # by which model, with my instructions for it. Its summary isn't shown,
  # but loaded into a popover when I ask.
  def compacting?
    return @compacting if defined?(@compacting)
    @compacting = message.compacting?
  end

  def compaction_label
    state = if compacting? then "Compacting"
    elsif message.interrupted? then "Compaction stopped"
    else "Compacted"
    end
    by = " by #{message.llm_model_name}" if message.llm_model_name.present?
    instructions = ": #{message.instructions.squish}" if message.instructions.present?
    cause = compaction_cause unless compacting?
    "#{state}#{cause}#{"," if cause && by}#{by}#{instructions}"
  end

  # What started a compaction by itself: before my message, mid-reply, or
  # an overflow, with the estimate then. One of mine says nothing.
  def compaction_cause
    at = ", at #{LlmModel.short_tokens(message.trigger_tokens)}" if message.trigger_tokens
    case message.trigger
    when "before_message" then " before your message#{at}"
    when "mid_reply" then " mid-reply#{at}"
    when "overflow" then " when the context overflowed"
    end
  end

  # Once it's written
  def summary?
    !compacting? && !message.interrupted? && message.content.present?
  end

  def summary_id = dom_id(message, :summary_popover)

  def summary_path
    chat = message.chat
    helpers.host_project_chat_compaction_path(chat.project.host, chat.project, chat, message)
  end

  def attached_html(match, index)
    upload = attachments.find(match[1]) or return ERB::Util.html_escape(match[0])
    html = Markdown.to_html(Attachments.markdown(upload), id: "#{dom_id(message)}_attached_#{index}", attachments:)
    tag.div(html, class: "attached", title: match[0].strip)
  end

  # Not on one with nothing of the model's in it, such as the skill I
  # activated by typing /name
  def footer?
    footer && !(message.content.blank? && message.output_tokens.nil? && !message.interrupted?)
  end
end
