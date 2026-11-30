# A project's running Ruby processes, as a card on its page, with the way
# to a REPL for the project, and replaced as they change
# (RubyProcessesBroadcast)
class RubyProcessesCardComponent < ApplicationComponent
  def self.target(project) = dom_id(project, :ruby_processes_card)

  def initialize(project:)
    @project = project
  end

  def processes
    @processes ||= RubyProcess.running.where(project: @project).includes(:chat, :host, :project).newest_first.to_a
  end
end
