module Rbbot
  # A connector's tool (see Connector) as an rbbot tool, one instance per
  # tool that isn't off, built from the connector's stored list at the start
  # of a reply (see Context#connector_tools), so RubyLLM's chats and
  # Claude's, through Rbbot::McpServer, both get it as they get rbbot's own.
  #
  # Its name is the connector's slug and the tool's (n2_run_query), cut to
  # NAME_LIMIT with a short hash, so Claude Code's mcp__rbbot__ prefix still
  # fits its limit of 64.
  #
  # A call is asked about first unless the tool's on Allow, read afresh, so
  # a change on the Connectors page counts from the next call. Ask asks
  # even on auto-run, which is for scripts and edits on my own machines,
  # while a connector reaches someone else's service. Nothing's sent before
  # the answer, so RubyLLM's running the call again from the top once it's
  # answered is safe.
  class ConnectorTool < Tool
    NAME_LIMIT = 52
    # More of a result than this is cut, and says so
    RESULT_LIMIT = 64.kilobytes
    # Keys of a JSON Schema some providers refuse in a tool's parameters
    SCHEMA_KEYS_DROPPED = %w[$schema $id $comment]

    def self.for(connectors)
      connectors.flat_map { |connector| connector.enabled_tools.map { |tool| new(connector, tool) } }
    end

    # The connector's slug and the tool's name, with anything but letters,
    # digits, _ and - as _
    def self.name_for(slug, tool_name)
      name = "#{slug}_#{tool_name}".gsub(/[^A-Za-z0-9_-]/, "_")
      return name if name.length <= NAME_LIMIT
      "#{name.first(NAME_LIMIT - 9)}_#{Digest::SHA256.hexdigest(name).first(8)}"
    end

    attr_reader :connector, :definition

    def initialize(connector, definition)
      @connector = connector
      @definition = definition
    end

    def name = @name ||= self.class.name_for(connector.slug, tool_name)

    # The tool's own name, as the server knows it
    def tool_name = definition["name"]

    def description(_context = nil)
      text = definition["description"].presence || definition["title"].presence || tool_name
      "#{connector.name}'s #{tool_name} (an MCP server's tool): #{text}"
    end

    def parameters(_context = nil)
      schema = definition["inputSchema"].is_a?(Hash) ? definition["inputSchema"].except(*SCHEMA_KEYS_DROPPED) : {}
      {"type" => "object", "properties" => {}}.merge(schema).merge("type" => "object")
    end

    def concurrent? = connector.read_only?(definition)

    def call(arguments, context)
      unless policy == "allow"
        decision = context.request_approval(:connector, {connector: connector.name, tool: tool_name, arguments:})
        return "The call wasn't made: #{(decision.reason || "the user declined it").chomp(".")}." unless decision.approved?
      end
      self.class.result_text(context.connector_client(connector).call_tool(tool_name, arguments))
    rescue ConnectorClient::SignInNeeded => e
      Connector.where(id: connector.id).update_all(status: "needs_sign_in", error: e.message, updated_at: Time.current)
      "Error: #{e.message} Tell the user: only they can sign in, on overbee's Connectors page."
    rescue ConnectorClient::Error => e
      "Error: #{e.message}"
    end

    # Its policy as it is now, not as it was when the reply started
    def policy
      policies = Connector.where(id: connector.id).pick(:tool_policies) || {}
      policies.fetch(tool_name, "off")
    end

    # What the model reads of tools/call's result: its text blocks, joined;
    # structuredContent as JSON when there's no text; a note of anything
    # else; "Error: " before an error's
    def self.result_text(result)
      parts = Array(result["content"]).filter_map { |block| block_text(block) }
      if parts.none? && result["structuredContent"]
        parts << JSON.pretty_generate(result["structuredContent"])
      end
      text = parts.join("\n\n").presence || "(no content)"
      text = "Error: #{text}" if result["isError"]
      cut(text)
    end

    def self.block_text(block)
      return block.to_s unless block.is_a?(Hash)
      case block["type"]
      when "text" then block["text"].to_s
      when "image", "audio" then "[#{block["type"]}: #{block["mimeType"]}, #{block["data"].to_s.bytesize * 3 / 4} bytes, which overbee can't show you yet]"
      when "resource" then resource_text(block["resource"].to_h)
      when "resource_link" then "[resource: #{[block["uri"], block["name"], block["description"]].compact_blank.join(" · ")}]"
      else "[#{block["type"]} content]"
      end
    end

    def self.resource_text(resource)
      return resource["text"].to_s if resource.key?("text")
      "[resource: #{resource["uri"]}, #{resource["mimeType"] || "binary"}, #{resource["blob"].to_s.bytesize * 3 / 4} bytes]"
    end

    def self.cut(text)
      return text if text.bytesize <= RESULT_LIMIT
      "#{text.byteslice(0, RESULT_LIMIT).scrub("")}\n[… the result was cut here, at #{RESULT_LIMIT.to_fs(:human_size)}, of #{text.bytesize.to_fs(:human_size)}. Ask for less, if the tool can be told to.]"
    end
  end
end
