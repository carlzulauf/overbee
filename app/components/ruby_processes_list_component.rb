# A project's running Ruby processes, in its Ruby processes widget, and
# replaced as they change (RubyProcessesBroadcast)
class RubyProcessesListComponent < ApplicationComponent
  def self.target(project) = dom_id(project, :ruby_processes_list)

  def initialize(project:)
    @project = project
  end

  def processes
    @processes ||= RubyProcess.running.where(project: @project).includes(:chat, :host, :project).newest_first.to_a
  end
end
