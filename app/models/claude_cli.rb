require "etc"
require "open3"

# Claude Code's `claude`, which a Claude server's models are reached through,
# signed in to a subscription with `claude auth login`. Overbee never handles
# the login: it only names the config directory claude keeps it in. Raises
# Error, with a message for people, when claude can't be run or doesn't make
# sense.
class ClaudeCli
  class Error < StandardError; end
  # The prompt's more than the model's context takes, so claude didn't ask it
  # (its result's terminal_reason is blocking_limit)
  class TooLong < Error; end

  # The CLI has no documented way to list its models, so they're known here,
  # each as a ModelServerClient::Listing. A plan may give a model less context
  # than this, which its replies say, and that replaces it (see ModelServer).
  MODELS = [
    ModelServerClient::Listing.new(id: "claude-fable-5-2", name: "Claude Fable 5.2", context_length: 1_000_000, max_context_length: nil, supports_tools: true),
    ModelServerClient::Listing.new(id: "claude-opus-5-6", name: "Claude Opus 5.6", context_length: 1_000_000, max_context_length: nil, supports_tools: true),
    ModelServerClient::Listing.new(id: "claude-sonnet-5-6", name: "Claude Sonnet 5.6", context_length: 1_000_000, max_context_length: nil, supports_tools: true),
    ModelServerClient::Listing.new(id: "claude-opus-5-5", name: "Claude Opus 5.5", context_length: 1_000_000, max_context_length: nil, supports_tools: true),
    ModelServerClient::Listing.new(id: "claude-sonnet-5-5", name: "Claude Sonnet 5.5", context_length: 1_000_000, max_context_length: nil, supports_tools: true),
    ModelServerClient::Listing.new(id: "claude-haiku-5-5", name: "Claude Haiku 5.5", context_length: 1_000_000, max_context_length: nil, supports_tools: true)
  ].freeze

  # How hard the model works on a reply, as --effort takes it, from least
  # to most. A chat picks one, medium unless I say.
  EFFORTS = %w[low medium high xhigh max].freeze

  AUTH_TIMEOUT = 15
  # How long a one-off question (see ask) may take, in seconds
  ASK_TIMEOUT = 180
  # rbbot's tools reach claude as an MCP server: this, started by claude, and
  # connected to the reply's socket (see Rbbot::McpServer)
  BRIDGE = Rails.root.join("bin/rbbot-mcp-bridge").to_s
  # How long claude waits on a tool call, in milliseconds: a day, since one
  # may wait on my approval. The server's own timeout in --mcp-config raises
  # both of Claude Code's limits, where MCP_TOOL_TIMEOUT leaves a call that
  # says nothing for 30 minutes to be abandoned.
  TOOL_TIMEOUT = 86_400_000
  # How long a slug of a working directory gets before it's cut (see
  # project_slug)
  SLUG_LENGTH = 200
  # What a reply turns off besides, which would put things in the model's
  # context that rbbot didn't: auto memory, the advisor tool (which asks
  # Opus), and CLAUDE.md files; and Claude Code's own compaction, since
  # overbee compacts a chat itself, from its records (see
  # Chat#compaction_due?), so what the model's given and what's recorded
  # stay the same conversation. The first of those stops auto-compaction,
  # the second manual and reactive compaction too.
  REPLY_ENV = {
    "CLAUDE_CODE_DISABLE_AUTO_MEMORY" => "1", "CLAUDE_CODE_DISABLE_ADVISOR_TOOL" => "1", "CLAUDE_CODE_DISABLE_CLAUDE_MDS" => "1",
    "DISABLE_AUTO_COMPACT" => "1", "DISABLE_COMPACT" => "1"
  }.freeze

  # What `claude auth status --json` says of a config directory. raw is its
  # whole answer, of which a server keeps the account's part.
  AuthStatus = Data.define(:signed_in, :subscription_type, :email, :org_name, :login_expires_at, :raw) do
    def self.from_json(json)
      new(signed_in: json["loggedIn"] == true, subscription_type: json["subscriptionType"].presence, email: json["email"].presence,
        org_name: json["orgName"].presence, login_expires_at: parse_time(json["loginExpiresAt"]), raw: json)
    end

    # An ISO 8601 string, as claude writes it now, or milliseconds since the
    # epoch, as JavaScript would
    def self.parse_time(value)
      case value
      when Numeric then Time.zone.at(value / 1000.0)
      when String then Time.zone.parse(value)
      end
    rescue ArgumentError
      nil
    end

    alias_method :signed_in?, :signed_in

    # "pro" as people write it: Pro
    def plan
      subscription_type&.titleize
    end
  end

  # claude on PATH, unless config.x.claude_path says where
  def self.binary
    Rails.configuration.x.claude_path.presence || "claude"
  end

  # A config directory as typed, ~ and all, as the absolute path claude is
  # given, under the same home directory claude's told is HOME
  def self.config_path(config_dir)
    File.expand_path(config_dir.sub(%r{\A~(?=/|\z)}, Dir.home))
  end

  # What claude is run with: only what it needs, so nothing of overbee's own
  # environment (its secrets, an ANTHROPIC_API_KEY that would bill tokens
  # rather than the subscription) reaches it. nix updates the binary, not
  # claude itself.
  def self.env(config_dir)
    {
      "HOME" => Dir.home, "USER" => Etc.getpwuid.name, "LANG" => ENV.fetch("LANG", "C.UTF-8"), "PATH" => ENV.fetch("PATH", ""),
      "CLAUDE_CONFIG_DIR" => config_path(config_dir), "DISABLE_AUTOUPDATER" => "1"
    }
  end

  # A reply's environment: the same, and nothing of Claude Code's own that
  # rbbot didn't ask for
  def self.reply_env(config_dir)
    env(config_dir).merge(REPLY_ENV)
  end

  # What a reply runs claude with: print mode, speaking stream JSON both
  # ways, with rbbot's system prompt and tools and nothing else of Claude
  # Code's (its built-in tools, other MCP servers, settings, slash
  # commands). rbbot does its own approvals, so its tools run without
  # asking, and anything that would ask is refused. --mcp-config and
  # --allowedTools take several values, so each is given one, followed by
  # another flag. --thinking-display, which --help doesn't list, gives
  # thinking its text. --replay-user-messages says each message written to
  # claude back as the model's given it (see ClaudeReply#steer). The effort
  # is the chat's. A session id resumes that session.
  def self.reply_arguments(model:, effort:, system_prompt:, socket:, session_id: nil)
    [
      "-p", "--input-format", "stream-json", "--output-format", "stream-json", "--verbose", "--include-partial-messages", "--replay-user-messages",
      "--model", model, "--effort", effort, "--system-prompt", system_prompt, "--thinking-display", "summarized",
      "--tools", "", "--mcp-config", mcp_config(socket), "--strict-mcp-config",
      "--allowedTools", "mcp__rbbot__*", "--permission-prompts", "none",
      "--setting-sources", "", "--disable-slash-commands",
      *(["--resume", session_id] if session_id)
    ]
  end

  # rbbot's MCP server, as --mcp-config takes it: the bridge, with overbee's
  # own ruby, by its path, since the machine may have none, to the reply's
  # socket
  def self.mcp_config(socket)
    {mcpServers: {rbbot: {command: RbConfig.ruby, args: [BRIDGE, socket], timeout: TOOL_TIMEOUT}}}.to_json
  end

  # Where a chat's claude runs: a directory of its own, empty, and the same
  # every time, since Claude Code keeps sessions by working directory. It's
  # outside the app's, so a deploy can't move it, and claude has nothing of
  # overbee's to read there.
  def self.chat_directory(chat_id)
    root = Rails.configuration.x.claude_chats_dir.presence || File.join(Dir.home, ".local/share/overbee/claude/chats")
    File.join(root.to_s, chat_id.to_s).tap { |directory| FileUtils.mkdir_p(directory) }
  end

  # Where claude keeps a session's file, which --resume needs: under its
  # config directory's projects, in a directory named for the working
  # directory as Claude Code names it (see project_slug). Claude Code takes
  # its working directory as the system gives it, with symlinks resolved.
  def self.session_path(config_dir, cwd, session_id)
    cwd = File.realpath(cwd) if File.directory?(cwd)
    File.join(config_path(config_dir), "projects", project_slug(cwd), "#{session_id}.jsonl")
  end

  # Claude Code 2.1's rule, read from its code: every character but a
  # letter or digit becomes -, so /home/me/.local is -home-me--local, and a
  # slug past SLUG_LENGTH is cut there, with a hash of the path after it
  def self.project_slug(path)
    slug = path.gsub(/[^a-zA-Z0-9]/, "-")
    return slug if slug.length <= SLUG_LENGTH
    "#{slug[0, SLUG_LENGTH]}-#{path_hash(path).abs.to_s(36)}"
  end

  # JavaScript's (hash << 5) - hash + code over the path's UTF-16 code
  # units, kept to 32 signed bits as JavaScript's | 0 keeps it
  def self.path_hash(path)
    hash = path.encode("UTF-16LE").unpack("v*").inject(0) { |sum, unit| ((sum << 5) - sum + unit) & 0xFFFF_FFFF }
    (hash >= 2**31) ? hash - 2**32 : hash
  end

  # What a rate_limit_event's rate_limit_info says, as a server keeps it:
  #
  #   "status"    allowed, allowed_warning or rejected (the limit's been hit)
  #   "window"    the window status is of (rateLimitType), such as five_hour
  #   "resets_at" when that window resets, as ISO 8601
  #   "windows"   each of unifiedWindows (five_hour, seven_day, …) by name,
  #               as {"used" => its utilization, from 0 to 1,
  #               "resets_at" => ISO 8601, "status" => as above}
  #
  # Times come as seconds since the epoch.
  def self.usage_limits(info)
    windows = (info["unifiedWindows"].is_a?(Hash) ? info["unifiedWindows"] : {}).filter_map do |name, window|
      next unless window.is_a?(Hash) && window["utilization"].is_a?(Numeric)
      [name, {"used" => window["utilization"].to_f, "resets_at" => epoch_time(window["resetsAt"]), "status" => window["status"]}.compact]
    end
    {"status" => info["status"], "window" => info["rateLimitType"], "resets_at" => epoch_time(info["resetsAt"]), "windows" => windows.to_h}.compact
  end

  def self.epoch_time(seconds)
    Time.at(seconds).utc.iso8601 if seconds.is_a?(Numeric)
  end

  # Starts a reply's claude in a chat's directory, in a process group of its
  # own, so Stop can signal whatever it started too. Returns popen3's stdin,
  # stdout, stderr and waiter, which the caller closes and reaps.
  #
  # Its own group means a signal to overbee's doesn't reach it, so if overbee
  # dies without reaping it, nothing here does later: under systemd, the
  # service's cgroup takes it along (KillMode=mixed kills what's left once
  # Puma's gone), and anywhere else it dies on its broken pipes once it next
  # writes, or its bridge does. Chat.interrupt_unfinished! sees to the chat.
  def self.start(config_dir, arguments, chdir:)
    Open3.popen3(reply_env(config_dir), binary, *arguments, unsetenv_others: true, pgroup: true, chdir: chdir)
  rescue Errno::ENOENT
    raise Error, not_found
  rescue SystemCallError => e
    raise Error, "Couldn't run claude: #{e.message}"
  end

  # Whether the config directory is signed in, and to what. Signed out,
  # claude exits 1 but still answers, so it's the answer that counts.
  def self.auth_status(config_dir, timeout: AUTH_TIMEOUT)
    output, errors = run(config_dir, "auth", "status", "--json", timeout: timeout)
    json = parse(output)
    raise Error, "claude auth status failed#{": #{errors.lines.first.strip}" if errors.present?}" unless json
    AuthStatus.from_json(json)
  end

  # Asks a model one thing, as a single turn with no tools, session or
  # settings, and returns its answer's text, such as a chat's title (see
  # ChatTitle). The prompt goes on stdin, as it may be long.
  def self.ask(config_dir, model:, prompt:, system_prompt:, timeout: ASK_TIMEOUT)
    output, errors = run(config_dir, *ask_arguments(model:, system_prompt:), stdin: prompt, timeout:, extra_env: REPLY_ENV)
    json = parse(output)
    raise Error, "claude didn't answer#{": #{errors.lines.first.strip}" if errors.present?}" unless json
    raise TooLong, "claude failed: #{json["result"]}" if json["is_error"] && json["terminal_reason"] == "blocking_limit"
    raise Error, "claude failed: #{json["result"].presence || json["subtype"]}" if json["is_error"]
    json["result"].to_s
  end

  def self.ask_arguments(model:, system_prompt:)
    [
      "-p", "--output-format", "json", "--model", model, "--system-prompt", system_prompt,
      "--tools", "", "--strict-mcp-config", "--setting-sources", "", "--disable-slash-commands", "--no-session-persistence"
    ]
  end

  # Runs claude to completion, in a process group of its own so a timeout
  # kills whatever it started too, returning its stdout and stderr. stdin,
  # if any, is written to it, on a thread, so a long one can't block.
  def self.run(config_dir, *args, timeout:, stdin: nil, extra_env: {})
    Open3.popen3(env(config_dir).merge(extra_env), binary, *args, unsetenv_others: true, pgroup: true, chdir: Dir.home) do |input, stdout, stderr, wait|
      Thread.new do
        input.write(stdin) if stdin
      rescue IOError, SystemCallError
        nil
      ensure
        input.close unless input.closed?
      end
      readers = [stdout, stderr].map { |io| Thread.new { io.read.to_s } }
      unless wait.join(timeout)
        Process.kill("KILL", -wait.pid)
        wait.join
        # its pipes close with it, before popen3 closes them under the readers
        readers.each { |reader| reader.join(1) }
        raise Error, "claude #{args.first(2).join(" ")} didn't answer in #{timeout} seconds"
      end
      readers.map(&:value)
    end
  rescue Errno::ENOENT
    raise Error, not_found
  rescue SystemCallError => e
    raise Error, "Couldn't run claude: #{e.message}"
  end

  def self.not_found
    "Couldn't find claude#{" at #{binary}" if binary.include?("/")}. Is Claude Code installed?"
  end

  def self.parse(output)
    json = JSON.parse(output)
    json if json.is_a?(Hash)
  rescue JSON::ParserError
    nil
  end
  private_class_method :run, :parse, :not_found, :path_hash, :epoch_time
end
