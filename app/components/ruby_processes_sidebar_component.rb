# A project's running Ruby processes, above its chats in the sidebar,
# hidden while there are none, and replaced as they change
# (RubyProcessesBroadcast)
class RubyProcessesSidebarComponent < ApplicationComponent
  def self.target(project) = dom_id(project, :ruby_processes)

  def initialize(project:)
    @project = project
  end

  def processes
    @processes ||= @project.persisted? ? RubyProcess.running.where(project: @project).includes(:chat, :host, :project).newest_first.to_a : []
  end
end
