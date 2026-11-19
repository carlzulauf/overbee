module RbbotCli
  # What the CLI remembers between runs, in ~/.config/rbbot/settings.json:
  # whether tool calls are shown (Ctrl+O)
  class Settings
    def initialize(path = File.join(RbbotCli.config_dir, "settings.json"))
      @path = path
    end

    def [](key) = read[key.to_s]

    def []=(key, value)
      FileUtils.mkdir_p(File.dirname(@path), mode: 0o700)
      File.write(@path, JSON.pretty_generate(read.merge(key.to_s => value)) + "\n")
    rescue SystemCallError
      nil
    end

    private

    def read
      File.exist?(@path) ? JSON.parse(File.read(@path)) : {}
    rescue JSON::ParserError, SystemCallError
      {}
    end
  end
end
