module Rbbot
  # The tools in lib/rbbot/tools/, found by listing the directory rather than
  # by tracking subclasses, which would miss tools development hasn't loaded
  # yet. Zeitwerk loads each file as it's named, and reloads a changed one.
  #
  # A chat offers Tools.functions(context) to the model, and hands each call
  # it makes to Tools.call, which never raises: a bad call, of a tool that
  # doesn't exist or with arguments that aren't JSON, is an error the model
  # reads, so it can try again. What it returns is the text the model reads,
  # or an Rbbot::Image, which only a context that takes images gets.
  module Tools
    DIRECTORY = Pathname(__dir__).join("tools")

    def self.all
      DIRECTORY.glob("*.rb").sort.map { |path| "Rbbot::Tools::#{path.basename(".rb").to_s.camelize}".constantize.new }
    end

    # The tools a chat's offered: those not turned off on the settings page
    # (see ContextToggle), and available in its context
    def self.available(context)
      disabled = ContextToggle.disabled(:tool)
      all.select { |tool| !disabled.include?(tool.name) && tool.available?(context) }
    end

    # A tool's name as the model's given it: as it is, or as Claude Code
    # names an MCP server's tool. One that's not a tool raises, so a prompt
    # can't name one that isn't there.
    def self.named(name, claude: false)
      raise ArgumentError, "there's no tool named #{name.inspect}" unless DIRECTORY.join("#{name}.rb").file?
      claude ? "#{ClaudeReply::TOOL_PREFIX}#{name}" : name.to_s
    end

    def self.find(name, context)
      available(context).find { |tool| tool.name == name.to_s }
    end

    def self.functions(context)
      available(context).map { |tool| tool.to_function(context) }
    end

    # Runs a call the model made. arguments is a Hash, or the JSON string the
    # API returned.
    def self.call(name, arguments, context)
      tool = find(name, context) or return "Error: there's no tool named #{name.inspect}. The tools are: #{available(context).map(&:name).join(", ")}."
      arguments = JSON.parse(arguments.presence || "{}") if arguments.is_a?(String) || arguments.nil?
      return "Error: the arguments must be a JSON object." unless arguments.is_a?(Hash)
      arguments = arguments.stringify_keys
      missing = tool.missing(arguments, context)
      return "Error: #{name} needs #{missing.to_sentence}." if missing.any?
      result = tool.call(arguments, context)
      result.is_a?(Image) ? result : result.to_s
    rescue JSON::ParserError => e
      "Error: the arguments aren't valid JSON (#{e.message.truncate(200)})."
    end
  end
end
