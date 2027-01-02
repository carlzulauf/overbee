# A child chat's report to its parent (see doc/ongoing/sub-agents/index.html): once
# a turn its parent's model started (Chat#turn_for_parent?) is over, what the
# child's model said last is sent to the parent as a message from overbee,
# which wakes it, or waits in its queue while it's replying, as a wait's
# does (Chat#queue!). Several children's, done while it replies, go to it
# together.
#
# A turn's over when the child's idle, failed, or was stopped, with nothing
# queued to carry it on, and no wait set to wake it. A turn I started
# answers me, and isn't reported: the child's model can tell its parent what
# it likes with message_parent. Nor is one whose model asked its parent a
# question (Chat#awaiting_parent), as the question was the report.
#
# Called at the end of every reply (ChatReplyJob), and when I stop one
# that's waiting on me. Each report is claimed with a single UPDATE of the
# child's last_reported_message_id, so it's sent once, whoever calls.
class AgentReport
  # Ends a reply without carrying on, as far as reporting's concerned
  OVER = %w[idle failed interrupted].freeze
  # How much of the child's reply goes in a report
  LIMIT = 16_000

  def self.deliver_if_due(chat)
    new(chat.reload).deliver_if_due
  end

  def initialize(chat)
    @chat = chat
  end

  def due?
    @chat.child? && @chat.turn_for_parent? && !@chat.awaiting_parent? && !@chat.archived? && @chat.status.in?(OVER) &&
      @chat.pending_wait.nil? && !@chat.queued_messages.exists? && last_message.present? &&
      (@chat.last_reported_message_id.nil? || @chat.last_reported_message_id < last_message.id)
  end

  # Sends it, if it's due and nothing else has. Returns the parent's queued
  # message, or nil.
  def deliver_if_due
    return unless due? && claim
    parent = @chat.parent
    return if parent.nil? || parent.archived?
    parent.deliver!(content, origin: "overbee")
  end

  def content
    <<~TEXT.strip
      #{Chat::SENT_BY_OVERBEE} Your agent `#{@chat.slug}` (#{model}) #{outcome}. Its report:

      <agent_report agent="#{@chat.slug}" status="#{@chat.status}">
      #{report}
      </agent_report>
      #{still_working}
    TEXT
  end

  private

  def last_message = @last_message ||= @chat.messages.last

  def claim
    Chat.where(id: @chat.id)
      .where("last_reported_message_id IS NULL OR last_reported_message_id < ?", last_message.id)
      .update_all(last_reported_message_id: last_message.id) == 1
  end

  def model
    effort = ", effort #{@chat.effort}" if @chat.claude?
    "#{@chat.model_display_name}#{effort}"
  end

  def outcome
    text = case @chat.status
    when "failed" then "failed"
    when "interrupted" then "was stopped"
    else "finished its turn"
    end
    (@chat.turn_origin == "both") ? "#{text}, which had a message from me in it too" : text
  end

  # What its model said last, since the last report, and why it failed, if
  # it did
  def report
    said = @chat.messages.where(role: "assistant", id: (@chat.last_reported_message_id.to_i + 1)..)
      .where.not(content: [nil, ""]).last&.content.to_s.strip
    said = "#{said[0, LIMIT]}\n… (cut short: read the rest with search_history, chat #{@chat.slug})" if said.length > LIMIT
    error = "It failed: #{@chat.error}" if @chat.status == "failed" && @chat.error.present?
    [said.presence || "(It said nothing.)", error].compact.join("\n\n")
  end

  def still_working
    others = @chat.parent.busy_children.where.not(id: @chat.id).pluck(:slug)
    "\nStill working: #{others.map { "`#{it}`" }.join(", ")}." if others.any?
  end
end
