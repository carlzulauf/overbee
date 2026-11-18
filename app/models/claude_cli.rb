require "etc"
require "open3"

# Claude Code's `claude`, which a Claude server's models are reached through,
# signed in to a subscription with `claude auth login`. Overbee never handles
# the login: it only names the config directory claude keeps it in. Raises
# Error, with a message for people, when claude can't be run or doesn't make
# sense.
class ClaudeCli
  class Error < StandardError; end

  # The CLI has no documented way to list its models, so they're known here,
  # each as a ModelServerClient::Listing. A plan may give a model less context
  # than this, which its replies say, and that replaces it (see ModelServer).
  MODELS = [
    ModelServerClient::Listing.new(id: "claude-opus-5-5", name: "Claude Opus 5.5", context_length: 1_000_000, max_context_length: nil, supports_tools: true),
    ModelServerClient::Listing.new(id: "claude-sonnet-5-5", name: "Claude Sonnet 5.5", context_length: 1_000_000, max_context_length: nil, supports_tools: true),
  ].freeze

  AUTH_TIMEOUT = 15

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
      "CLAUDE_CONFIG_DIR" => config_path(config_dir), "DISABLE_AUTOUPDATER" => "1",
    }
  end

  # Whether the config directory is signed in, and to what. Signed out,
  # claude exits 1 but still answers, so it's the answer that counts.
  def self.auth_status(config_dir, timeout: AUTH_TIMEOUT)
    output, errors = run(config_dir, "auth", "status", "--json", timeout: timeout)
    json = parse(output)
    raise Error, "claude auth status failed#{": #{errors.lines.first.strip}" if errors.present?}" unless json
    AuthStatus.from_json(json)
  end

  # Runs claude to completion, in a process group of its own so a timeout
  # kills whatever it started too, returning its stdout and stderr
  def self.run(config_dir, *args, timeout:)
    Open3.popen3(env(config_dir), binary, *args, unsetenv_others: true, pgroup: true, chdir: Dir.home) do |stdin, stdout, stderr, wait|
      stdin.close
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
    raise Error, "Couldn't find claude#{" at #{binary}" if binary.include?("/")}. Is Claude Code installed?"
  rescue SystemCallError => e
    raise Error, "Couldn't run claude: #{e.message}"
  end

  def self.parse(output)
    json = JSON.parse(output)
    json if json.is_a?(Hash)
  rescue JSON::ParserError
    nil
  end
  private_class_method :run, :parse
end
