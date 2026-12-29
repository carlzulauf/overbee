# Full-text search over what's in chats: messages, the model's thinking,
# the scripts it ran with execute_ruby, and its other tool calls, ranked
# together by bm25. The search_history tool, the sidebar's search
# (ChatSearch) and the search across projects (GlobalSearch) all use it.
#
# history_search, an FTS5 table, has a row for each, kept in step by the
# records' callbacks rather than triggers, which schema.rb can't hold, so
# changes made around them (update_all, delete_all) miss it. A row's id is
# its record's id times SLOTS plus its kind's code, so a record's row is
# replaced without a scan, as a message's is many times while it streams.
# Its kind, record, chat and time (epoch seconds) are kept beside its text,
# unindexed, to filter by.
#
#   HistorySearch.new("deploy nax", chats: project.chats, kinds: %w[script]).hits(limit: 10)
class HistorySearch
  KINDS = %w[message thinking script tool]
  CODES = KINDS.each_with_index.to_h { |kind, index| [kind, index + 1] }
  SLOTS = 8
  MODELS = {"message" => "Message", "thinking" => "Message", "script" => "Script", "tool" => "ToolCall"}
  # Snippet markers, as Markdown bold, which the model reads as it is
  MARK = ["**", "**"]
  # Tool calls that aren't indexed: execute_ruby's are, as their scripts, and
  # a search's results would only find themselves
  UNINDEXED_TOOLS = %w[execute_ruby search_history search_scripts]

  # record is the Message, Script or ToolCall, and chat its chat, which a
  # script may not have
  Hit = Data.define(:kind, :record, :chat, :created_at, :snippet, :rank)

  # Writes the record's row, or removes it when body is blank. In a
  # connection of its own, with_connection, so a reply's threads, which save
  # records for as long as they live, don't keep it leased afterwards.
  def self.index(kind, id, body, chat_id:, created_at:)
    ActiveRecord::Base.with_connection do |connection|
      connection.exec_delete("DELETE FROM history_search WHERE rowid = ?", "History Unindex", [rowid(kind, id)])
      next if body.blank?
      connection.exec_insert("INSERT INTO history_search (rowid, body, kind, record_id, chat_id, created_at) VALUES (?, ?, ?, ?, ?, ?)",
        "History Index", [rowid(kind, id), body, kind, id, chat_id, created_at.to_i])
    end
  end

  def self.unindex(kind, id) = index(kind, id, nil, chat_id: nil, created_at: nil)

  def self.rowid(kind, id) = id * SLOTS + CODES.fetch(kind)

  # The query as FTS5 takes it: every word as a prefix, and each needed.
  # FTS5's own syntax isn't exposed, since a model's query would trip on it.
  def self.fts_query(query)
    words = query.to_s.scan(/[[:alnum:]_]+/)
    words.map { |word| %("#{word}"*) }.join(" ").presence
  end

  attr_reader :query, :kinds, :chats, :since, :before

  # chats, a relation, limits it to theirs, which leaves out scripts run
  # outside a chat; since and before to a time range; order is :rank, best
  # first, or :newest
  def initialize(query, kinds: KINDS, chats: nil, since: nil, before: nil, order: :rank, mark: MARK, words: 16)
    @query = query
    @kinds = kinds
    @chats = chats
    @since = since
    @before = before
    @order = order
    @mark = mark
    @words = words
  end

  def hits(limit:)
    match = self.class.fts_query(query) or return []
    load(ActiveRecord::Base.with_connection { it.select_all(sql(match, limit), "History Search").to_a })
  end

  private

  def sql(match, limit)
    conditions = {"history_search MATCH ?" => match, "kind IN (?)" => kinds}
    conditions["created_at >= ?"] = since.to_i if since
    conditions["created_at < ?"] = before.to_i if before
    where = conditions.map { |condition, value| sanitize(condition, value) }
    # Added after, so a ? in its SQL isn't taken for a placeholder
    where << "chat_id IN (#{chats.select(:id).to_sql})" if chats
    order = (@order == :newest) ? "created_at DESC, rowid DESC" : "rank"
    snippet = sanitize("snippet(history_search, 0, ?, ?, '…', ?)", *@mark, @words)
    <<~SQL
      SELECT kind, record_id, chat_id, created_at, #{snippet} AS snippet, bm25(history_search) AS rank
      FROM history_search WHERE #{where.join(" AND ")} ORDER BY #{order} LIMIT #{limit.to_i}
    SQL
  end

  def sanitize(sql, *values) = ActiveRecord::Base.sanitize_sql_array([sql, *values])

  # The rows' records and chats, in two queries a kind, leaving out a row
  # whose record's gone
  def load(rows)
    records = rows.group_by { it["kind"] }.to_h do |kind, of_kind|
      [kind, MODELS.fetch(kind).constantize.where(id: of_kind.pluck("record_id")).index_by(&:id)]
    end
    chats = Chat.where(id: rows.pluck("chat_id").compact).includes(:project).index_by(&:id)
    rows.filter_map do |row|
      record = records.dig(row["kind"], row["record_id"]) or next
      Hit.new(kind: row["kind"], record:, chat: chats[row["chat_id"]], created_at: Time.zone.at(row["created_at"]),
        snippet: row["snippet"], rank: row["rank"])
    end
  end
end
