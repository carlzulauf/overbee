require "json"
require "socket"
require "fileutils"
require "io/console"

# A terminal interface to overbee's rbbot chats, as a client of overbee's
# API and Action Cable: replies run on the server, as they do for the web,
# and either can carry a chat on (see overbee's doc/completed/rbbot-cli.md).
module RbbotCli
  # Something to tell the person, and stop
  class Error < StandardError; end

  # The config directory: ~/.config/rbbot, or under XDG_CONFIG_HOME
  def self.config_dir
    File.join(ENV["XDG_CONFIG_HOME"].to_s.empty? ? File.join(Dir.home, ".config") : ENV["XDG_CONFIG_HOME"], "rbbot")
  end
end

require_relative "rbbot_cli/version"
require_relative "rbbot_cli/server"
require_relative "rbbot_cli/credentials"
require_relative "rbbot_cli/settings"
require_relative "rbbot_cli/terminal"
require_relative "rbbot_cli/ansi"
require_relative "rbbot_cli/client"
require_relative "rbbot_cli/login"
require_relative "rbbot_cli/table"
require_relative "rbbot_cli/lists"
require_relative "rbbot_cli/system_prompt"
require_relative "rbbot_cli/highlighter"
require_relative "rbbot_cli/markdown"
require_relative "rbbot_cli/transcript"
require_relative "rbbot_cli/keys"
require_relative "rbbot_cli/line_editor"
require_relative "rbbot_cli/screen"
require_relative "rbbot_cli/cable"
require_relative "rbbot_cli/repl"
require_relative "rbbot_cli/session"
require_relative "rbbot_cli/options"
require_relative "rbbot_cli/cli"
