# A Ruby script rbbot ran on a host, or refused to: as the model wrote it,
# as it ran (the same, now that nothing is autocorrected), the linter's
# findings, and its output. Model
# scripts come from execute_ruby; the other tools and the environment probe
# run their own Ruby the same way, so they're kept too.
#
# scripts_search, an FTS5 table, indexes the source and output by row id.
# It's kept in step here rather than by triggers, which schema.rb can't hold,
# so changes made around the callbacks (update_all, delete_all) miss it.
class Script < ApplicationRecord
  STATUSES = %w[running ran timed_out stopped failed rejected declined]
  # Snippet markers, as Markdown bold, which the model reads as it is
  MARK = ["**", "**"]

  belongs_to :chat, optional: true
  belongs_to :tool_call, optional: true
  belongs_to :ruby_process, optional: true

  validates :tool, :source, :host_name, :directory, presence: true
  validates :status, inclusion: {in: STATUSES}

  after_save :index_search
  after_destroy :unindex_search

  scope :by_models, -> { where(tool: "execute_ruby") }

  # Scripts matching query, best first, each with a snippet of where it
  # matched. Each word must appear, as a prefix of a word in the source or
  # output; FTS5's own syntax isn't exposed, since a model's query would trip
  # on it. Chains like any relation.
  def self.search(query, mark: MARK, words: 16)
    match = fts_query(query) or return none
    snippet = sanitize_sql_array(["snippet(scripts_search, -1, ?, ?, '…', ?)", *mark, words])
    select("scripts.*", "#{snippet} AS snippet", "bm25(scripts_search) AS rank")
      .joins("JOIN scripts_search ON scripts_search.rowid = scripts.id")
      .where("scripts_search MATCH ?", match)
      .reorder(Arel.sql("bm25(scripts_search)"))
  end

  def self.fts_query(query)
    words = query.to_s.scan(/[[:alnum:]_]+/)
    words.map { |word| %("#{word}"*) }.join(" ").presence
  end

  def ran? = %w[ran timed_out stopped].include?(status)
  def success? = status == "ran" && exit_status == 0
  def lint_result = lint && Rbbot::Lint::Result.from_h(lint)

  def output
    [stdout, stderr].compact_blank.join("\n")
  end

  # All of what the script wrote to stdout, as it ran, which a tool may have
  # kept only some of in the record (see Rbbot::Context#run_ruby's
  # record_stdout). Once the record's loaded again, it's what was kept.
  attr_writer :full_stdout

  def full_stdout = @full_stdout || stdout

  private

  # with_connection, as Message#index_search is, so a reply's threads
  # don't keep a connection leased after saving a script
  def index_search
    self.class.with_connection do |connection|
      connection.exec_delete("DELETE FROM scripts_search WHERE rowid = ?", "Script Unindex", [id])
      connection.exec_insert("INSERT INTO scripts_search (rowid, source, output) VALUES (?, ?, ?)",
        "Script Index", [id, source_run.presence || source, output])
    end
  end

  def unindex_search
    self.class.with_connection { |connection| connection.exec_delete("DELETE FROM scripts_search WHERE rowid = ?", "Script Unindex", [id]) }
  end
end
