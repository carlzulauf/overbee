require "optparse"

module RbbotCli
  # What rbbot was asked to do
  class Options
    attr_reader :host, :machine, :model, :resume, :effort, :auto, :command, :all, :json

    def initialize(argv)
      @command = :session
      @all = false
      @json = false
      parser.parse!(argv.dup).then do |rest|
        raise Error, "rbbot takes no arguments but options: #{rest.join(" ")}. See rbbot --help." if rest.any?
      end
    rescue OptionParser::ParseError => e
      raise Error, "#{e.message}. See rbbot --help."
    end

    def help = parser.help

    private

    def parser
      @parser ||= OptionParser.new do |opts|
        opts.banner = "Usage: rbbot [options]\n\nrbbot's chats in a terminal, as on overbee's web. With no options, a new chat in this directory's project.\n\n"
        opts.on("--resume SLUG", "Carry a chat on, on the model it last used") { @resume = it }
        opts.on("--model SLUG", "A new chat's model, or a resumed one's from now on (see --list-models)") { @model = it }
        opts.on("--effort EFFORT", "How hard a Claude model works: low, medium, high, xhigh or max") { @effort = it }
        opts.on("--auto", "Run scripts and edits without asking") { @auto = true }
        opts.on("--list", "This project's chats that aren't archived") { @command = :list }
        opts.on("--all", "With --list, every project's") { @all = true }
        opts.on("--list-models", "The models a chat can be on") { @command = :list_models }
        opts.on("--system-prompt", "What a new chat here would give the model, piece by piece, with sizes") { @command = :system_prompt }
        opts.on("--json", "With --system-prompt, as JSON") { @json = true }
        opts.on("--host URL", "The overbee to talk to (RBBOT_HOST, or #{Server::DEFAULT})") { @host = it }
        opts.on("--machine NAME", "The machine a new chat's scripts run on, if not this one") { @machine = it }
        opts.on("--login", "Sign in again at the overbee") { @command = :login }
        opts.on("--logout", "Sign out at the overbee") { @command = :logout }
        opts.on("--version", "rbbot's version") { @command = :version }
        opts.on("-h", "--help", "This") { @command = :help }
      end
    end
  end
end
