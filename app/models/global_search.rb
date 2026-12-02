# The search across every project, on the machines page and its own page
# (SearchesController): attachments whose filename has each word of the
# query, and chats whose title does, or one of whose messages matches it
# (as Chat.search matches), newest first. A chat comes up once, with a
# snippet of its newest matching message. Only enabled machines' projects
# are searched, since their pages are the only ones that open.
#
#   GlobalSearch.new("invoice").results  # => [Result, ...], newest first
#   GlobalSearch.recent_chats             # before a search is entered
class GlobalSearch
  MARK = ChatSearch::MARK
  LIMIT = 50
  RECENT = 10
  # Matching messages looked at for their chats, newest first
  MESSAGE_LIMIT = 500

  # kind is :attachment or :chat. upload is an ActiveStorage::Attachment,
  # anchor the matching message's, and at when it was added, or when the
  # chat last matched or was active.
  Result = Data.define(:kind, :project, :chat, :upload, :anchor, :snippet, :at) do
    def self.chat(chat, at:, anchor: nil, snippet: nil)
      new(kind: :chat, project: chat.project, chat:, upload: nil, anchor:, snippet:, at:)
    end

    def self.attachment(upload)
      new(kind: :attachment, project: upload.record, chat: nil, upload:, anchor: nil, snippet: nil, at: upload.created_at)
    end

    def snippet_html
      ERB::Util.html_escape(snippet.to_s).to_str.gsub(MARK.first, "<mark>").gsub(MARK.last, "</mark>").html_safe
    end
  end

  attr_reader :query

  def initialize(query)
    @query = query.to_s.strip
  end

  def words = query.scan(/[[:alnum:]_.-]+/).first(10)

  def results
    return [] if words.empty?
    (attachments + chats).sort_by { [-it.at.to_f, it.kind] }.first(LIMIT)
  end

  # The newest uploads and most recently active chats, archived ones aside
  def self.recent_attachments(limit = RECENT)
    uploads.order(created_at: :desc, id: :desc).limit(limit).map { Result.attachment(it) }
  end

  def self.recent_chats(limit = RECENT)
    Chat.active.joins(project: :host).where(hosts: {enabled: true})
      .includes(project: :host).recent.limit(limit)
      .map { Result.chat(it, at: it.last_message_at || it.created_at) }
  end

  # Every enabled machine's project's uploads, with their blobs and projects
  def self.uploads
    ActiveStorage::Attachment.where(record_type: "Project", name: "uploads")
      .joins(:blob).joins("JOIN projects ON projects.id = active_storage_attachments.record_id")
      .joins("JOIN hosts ON hosts.id = projects.host_id").where(hosts: {enabled: true})
      .preload(:blob, record: :host)
  end

  private

  def attachments
    scope = words.reduce(self.class.uploads) do |scope, word|
      scope.where("active_storage_blobs.filename LIKE ? ESCAPE '\\'", "%#{like(word)}%")
    end
    scope.order(created_at: :desc, id: :desc).limit(LIMIT).map { Result.attachment(it) }
  end

  # Chats with a matching message, at its time, then those matching only by
  # title, at their last activity
  def chats
    found = message_matches
    titled = title_matches.where.not(id: found.keys)
    found.values + titled.map { Result.chat(it, at: it.last_message_at || it.created_at) }
  end

  def message_matches
    match = Script.fts_query(query) or return {}
    snippet = ActiveRecord::Base.sanitize_sql_array(["snippet(messages_search, 0, ?, ?, '…', ?)", *MARK, 16])
    messages = Message.select("messages.*", "#{snippet} AS snippet")
      .joins("JOIN messages_search ON messages_search.rowid = messages.id")
      .joins(chat: {project: :host}).where(hosts: {enabled: true})
      .where("messages_search MATCH ?", match)
      .includes(chat: {project: :host})
      .reorder(id: :desc).limit(MESSAGE_LIMIT)
    messages.each_with_object({}) do |message, found|
      found[message.chat_id] ||= Result.chat(message.chat, at: message.created_at,
        anchor: ActionView::RecordIdentifier.dom_id(message), snippet: message.snippet)
    end
  end

  def title_matches
    scope = Chat.joins(project: :host).where(hosts: {enabled: true}).includes(project: :host)
    words.reduce(scope) { |scope, word| scope.where("chats.title LIKE ? ESCAPE '\\'", "%#{like(word)}%") }
      .recent.limit(LIMIT)
  end

  def like(text) = ActiveRecord::Base.sanitize_sql_like(text.to_s)
end
