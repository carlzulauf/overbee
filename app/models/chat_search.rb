# What the sidebar's search finds in a project's chats, archived ones
# included: messages, the scripts the chats ran, and their other tool calls
# (see HistorySearch), best first, each opening its chat at the message or
# tool call it was in. The model's thinking is left out, as the chat shows
# it folded away.
class ChatSearch
  # Snippet markers that can't be in a message, so the snippet can be
  # escaped and then marked
  MARK = ["\u0002", "\u0003"]
  LIMIT = 30
  KINDS = %w[message script tool]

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
    return [] unless project.persisted?
    HistorySearch.new(query, kinds: KINDS, chats: project.chats, mark: MARK).hits(limit: LIMIT).map do |hit|
      Result.new(kind: (hit.kind == "message") ? :message : :script, chat: hit.chat, anchor: anchor(hit), snippet: hit.snippet, rank: hit.rank)
    end
  end

  private

  def anchor(hit)
    return ActionView::RecordIdentifier.dom_id(hit.record) unless hit.kind == "script"
    "tool_call_#{hit.record.tool_call_id}" if hit.record.tool_call_id
  end
end
