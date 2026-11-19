require "tmpdir"
require "stringio"
require_relative "../lib/rbbot_cli"

RSpec.configure do |config|
  config.disable_monkey_patching!
  config.order = :random

  # Settings and credentials in a directory of their own
  config.around do |example|
    Dir.mktmpdir("rbbot-config") do |dir|
      previous = ENV["XDG_CONFIG_HOME"]
      ENV["XDG_CONFIG_HOME"] = dir
      example.run
    ensure
      ENV["XDG_CONFIG_HOME"] = previous
    end
  end
end

# A terminal of a given width, or a pipe, writing to a string
def terminal(tty: true, width: 80)
  RbbotCli::Terminal.new(StringIO.new, tty: tty, width: width)
end

def plain(text) = RbbotCli::Terminal.strip(text)
