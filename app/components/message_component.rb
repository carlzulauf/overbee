# A message in a chat. Mine are bubbles on the right, as typed. The model's
# are full width and unboxed, its Markdown rendered here rather than in the
# browser, so a reply that's still streaming is never half parsed, with the
# tools it called below, where it called them.
class MessageComponent < ViewComponent::Base
  def initialize(message:)
    @message = message
  end

  attr_reader :message

  def content_html
    Markdown.to_html(message.content)
  end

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
    "#{state}#{by}#{instructions}"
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

  # Not on one with nothing of the model's in it, such as the skill I
  # activated by typing /name
  def footer?
    footer && !(message.content.blank? && message.output_tokens.nil? && !message.interrupted?)
  end
end
