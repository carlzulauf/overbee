# What the sidebar's search finds in a project's chats, archived ones
# included: messages (Chat.search) and the scripts the chats ran
# (Script.search), together, best first, each opening its chat at the
# message or tool call it was in.
class ChatSearch
  # Snippet markers that can't be in a message, so the snippet can be
  # escaped and then marked
  MARK = ["\u0002", "\u0003"]
  LIMIT = 30

  Result = Data.define(:kind, :chat, :anchor, :snippet, :rank) do
    def snippet_html
      ERB::Util.html_escape(snippet.to_s).to_str.gsub(MARK.first, "<mark>").gsub(MARK.last, "</mark>").html_safe
    end
  end

  attr_reader :project, :query

  def initialize(project, query)
    @project = project
    @query = query.to_s.strip
  end

  def results
    return [] unless project.persisted? && Script.fts_query(query)
    (messages + scripts).sort_by(&:rank).first(LIMIT)
  end

  private

  def messages
    Chat.search(project, query, mark: MARK).limit(LIMIT).map do |message|
      Result.new(kind: :message, chat: message.chat, anchor: ActionView::RecordIdentifier.dom_id(message), snippet: message.snippet, rank: message.rank)
    end
  end

  def scripts
    Script.search(query, mark: MARK).where(chat_id: project.chats.select(:id)).includes(:chat).limit(LIMIT).map do |script|
      Result.new(kind: :script, chat: script.chat, anchor: ("tool_call_#{script.tool_call_id}" if script.tool_call_id), snippet: script.snippet, rank: script.rank)
    end
  end
end
