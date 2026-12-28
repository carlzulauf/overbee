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
    # (see ContextToggle), and available in its context, then its
    # connectors' tools that aren't off (see Rbbot::ConnectorTool)
    def self.available(context)
      disabled = ContextToggle.disabled(:tool)
      all.select { |tool| !disabled.include?(tool.name) && tool.available?(context) } + connector_tools(context)
    end

    def self.connector_tools(context)
      context.respond_to?(:connector_tools) ? context.connector_tools : []
    end

    # A tool's name as the model's given it: as it is, or as Claude Code
    # names an MCP server's tool. One that's not a tool, rbbot's or one of
    # the context's connectors', raises, so a prompt can't name one that
    # isn't there.
    def self.named(name, claude: false, context: nil)
      known = DIRECTORY.join("#{name}.rb").file? || connector_tools(context).any? { it.name == name.to_s }
      raise ArgumentError, "there's no tool named #{name.inspect}" unless known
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
      tool = find(name, context) or return "Error: there's no tool named #{name.inspect}. The tools are: #{available(context).map { context.tool(it.name) }.join(", ")}."
      if arguments.is_a?(String) || arguments.nil?
        arguments, error = parse(arguments)
        return error if error
      end
      return "Error: the arguments must be a JSON object." unless arguments.is_a?(Hash)
      arguments = arguments.stringify_keys
      missing = tool.missing(arguments, context)
      return "Error: #{context.tool(tool.name)} needs #{missing.to_sentence}." if missing.any?
      result = tool.call(arguments, context)
      result.is_a?(Image) ? result : result.to_s
    end

    # The arguments the API returned as JSON, parsed, or nil and the error
    # the model reads when they aren't JSON. Only these: a JSON error inside
    # a tool is the tool's own, not the arguments' fault.
    def self.parse(json)
      [JSON.parse(json.presence || "{}")]
    rescue JSON::ParserError => e
      [nil, "Error: the arguments aren't valid JSON (#{e.message.truncate(200)})."]
    end
  end
end
