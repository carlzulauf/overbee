module Rbbot
  # A tool the model can call. Each is a class in lib/rbbot/tools/, one per
  # file, found by Rbbot::Tools. A tool declares its description and
  # parameters (a JSON Schema object), and implements #call, which gets the
  # arguments, with string keys as the model sent them, and a Rbbot::Context.
  # It returns the text the model reads.
  #
  #   class Rbbot::Tools::Hello < Rbbot::Tool
  #     description "Says hello"
  #     parameters properties: { name: { type: "string" } }, required: %w[name]
  #
  #     def call(arguments, context)
  #       context.run_ruby(%(puts "Hello, #{arguments["name"]}"), tool: name, lint: false, approve: false).stdout
  #     end
  #   end
  #
  # A tool whose description or parameters depend on the chat, as
  # activate_skill's do, overrides #description or #parameters, which take
  # the context. #available? leaves a tool out of a chat.
  class Tool
    class << self
      def tool_name = name.demodulize.underscore

      def description(text = nil)
        text ? @description = text : @description
      end

      def parameters(schema = nil, **properties)
        schema ||= properties.presence
        schema ? @parameters = {type: "object", **schema}.deep_stringify_keys : (@parameters || {"type" => "object", "properties" => {}})
      end

      # Calls of the tool can run at the same time as each other. Claude Code
      # runs a turn's calls of an MCP tool at once only when it's told the
      # tool is read-only, so that's what it's told (readOnlyHint), though
      # execute_ruby's scripts change things: overbee asks for approval
      # itself, and a chat's scripts run in parallel in its Ruby process.
      def concurrent! = @concurrent = true
      def concurrent? = !!@concurrent
    end

    # From the instance, so one class can be many tools, as a connector's
    # are (see Rbbot::ConnectorTool)
    def name = self.class.tool_name
    def description(_context = nil) = self.class.description
    def parameters(_context = nil) = self.class.parameters
    def available?(_context) = true
    def concurrent? = self.class.concurrent?

    # Another tool's name, for a description to name it by, as the model's
    # given it (see Context#tool)
    def tool(name, context) = Tools.named(name, claude: context&.claude?, context:)

    def call(arguments, context)
      raise NotImplementedError
    end

    # The tool as the chat completions API takes it
    def to_function(context = nil)
      {type: "function", function: {name:, description: description(context), parameters: parameters(context)}}
    end

    # The tool as MCP's tools/list gives it, for Claude Code (see
    # Rbbot::McpServer)
    def to_mcp(context = nil)
      tool = {name:, description: description(context), inputSchema: parameters(context)}
      concurrent? ? tool.merge(annotations: {readOnlyHint: true}) : tool
    end

    # The required arguments missing from a call, which a weaker model will
    # sometimes leave out
    def missing(arguments, context = nil)
      Array(parameters(context)["required"]) - arguments.compact.keys.map(&:to_s)
    end
  end
end
