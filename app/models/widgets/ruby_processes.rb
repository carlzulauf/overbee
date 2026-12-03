# The project's running Ruby processes, kept up to date as they change
# (RubyProcessesBroadcast), and the way to a REPL for the project
class Widgets::RubyProcesses < Widgets::Base
  self.title = "Ruby processes"
  self.description = "rbbot's Ruby processes for the project, and a REPL"
  self.default = true
end
