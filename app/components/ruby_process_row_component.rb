# A running Ruby process: whose it is, its age, memory and scripts, its REPL
# and a way to end it
class RubyProcessRowComponent < ApplicationComponent
  with_collection_parameter :process

  def initialize(process:)
    @process = process
  end

  def repl? = @process.repl?

  # How old it is, how much memory it has and how many scripts it's run
  def details
    age = distance_of_time_in_words_to_now(@process.started_at).delete_prefix("about ").sub("less than a minute", "just now")
    memory = number_to_human_size(@process.memory, precision: 2) if @process.memory
    scripts = pluralize(@process.scripts_count, "script") if @process.scripts_count.positive?
    [age, memory, scripts].compact.join(" · ")
  end

  def path = host_project_ruby_process_path(@process.host, @process.project, @process.name)
end
