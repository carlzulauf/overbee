# A Ruby script rbbot ran on a host, or refused to: as the model wrote it,
# as it ran (the same, now that nothing is autocorrected), the linter's
# findings, and its output. Model
# scripts come from execute_ruby; the other tools and the environment probe
# run their own Ruby the same way, so they're kept too.
#
# The model's scripts, execute_ruby's, are searched with the rest of chats'
# history (see HistorySearch), by their source and output.
class Script < ApplicationRecord
  STATUSES = %w[running ran timed_out stopped failed rejected declined]

  belongs_to :chat, optional: true
  belongs_to :tool_call, optional: true
  belongs_to :ruby_process, optional: true

  validates :tool, :source, :host_name, :directory, presence: true
  validates :status, inclusion: {in: STATUSES}

  after_save :index_history, if: :by_model?
  after_destroy -> { HistorySearch.unindex("script", id) }, if: :by_model?

  scope :by_models, -> { where(tool: "execute_ruby") }

  def by_model? = tool == "execute_ruby"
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

  def index_history
    HistorySearch.index("script", id, [source_run.presence || source, stdout, stderr].compact_blank.join("\n"), chat_id:, created_at:)
  end
end
