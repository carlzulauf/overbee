require "rails_helper"
require "support/claude_stubs"

RSpec.describe ClaudeCli do
  describe ".auth_status" do
    it "says what a signed-in config directory is signed in to" do
      status = ClaudeCli.auth_status(claude_config_dir(subscription_type: "team", org_name: "Work", login_expires_at: "2026-12-24T09:30:00.000Z"))

      expect(status).to have_attributes(signed_in?: true, subscription_type: "team", plan: "Team", email: "me@example.com", org_name: "Work",
        login_expires_at: Time.utc(2026, 12, 24, 9, 30))
      expect(status.raw).to include("authMethod" => "claude.ai", "planTier" => "pro")
    end

    it "takes a login's expiry in milliseconds, as JavaScript writes it" do
      status = ClaudeCli.auth_status(claude_config_dir(login_expires_at: Time.utc(2026, 12, 24).to_i * 1000))
      expect(status.login_expires_at).to eq(Time.utc(2026, 12, 24))
    end

    it "says when it's signed out, which claude answers while exiting 1" do
      status = ClaudeCli.auth_status(claude_config_dir(signed_in: false))
      expect(status).to have_attributes(signed_in?: false, subscription_type: nil, email: nil, login_expires_at: nil)
    end

    it "runs claude with only what it needs of the environment, and the directory expanded" do
      dir = claude_config_dir
      home = File.dirname(dir)
      allow(Dir).to receive(:home).and_return(home)
      ENV["ANTHROPIC_API_KEY"] = "sk-ant-api-secret"
      ClaudeCli.auth_status("~/#{File.basename(dir)}")

      call = claude_calls(dir).sole
      expect(call["argv"]).to eq(%w[auth status --json])
      expect(call["env"].keys).to match_array(%w[HOME USER LANG PATH CLAUDE_CONFIG_DIR DISABLE_AUTOUPDATER])
      expect(call["env"]).to include("CLAUDE_CONFIG_DIR" => dir, "HOME" => home, "DISABLE_AUTOUPDATER" => "1")
    ensure
      ENV.delete("ANTHROPIC_API_KEY")
    end

    it "says why when claude fails, hangs or can't be found" do
      expect { ClaudeCli.auth_status(claude_config_dir(auth: "fail")) }
        .to raise_error(ClaudeCli::Error, "claude auth status failed: Error: something broke")
      expect { ClaudeCli.auth_status(claude_config_dir(auth: "hang"), timeout: 0.5) }
        .to raise_error(ClaudeCli::Error, "claude auth status didn't answer in 0.5 seconds")

      allow(Rails.configuration.x).to receive(:claude_path).and_return("/nonexistent/claude")
      expect { ClaudeCli.auth_status(claude_config_dir) }
        .to raise_error(ClaudeCli::Error, "Couldn't find claude at /nonexistent/claude. Is Claude Code installed?")
    end
  end

  describe ".reply_arguments" do
    let(:arguments) { ClaudeCli.reply_arguments(model: "claude-opus-5-5", effort: "high", system_prompt: "You are rbbot.", socket: "/run/user/1000/overbee/mcp-1.sock") }

    def value(flag, argv = arguments) = argv[argv.index(flag) + 1]

    it "runs print mode, in stream JSON both ways, with partial messages and thinking's text" do
      expect(arguments.first).to eq("-p")
      expect(arguments).to include("--verbose", "--include-partial-messages")
      expect([value("--input-format"), value("--output-format"), value("--thinking-display")]).to eq(%w[stream-json stream-json summarized])
      expect([value("--model"), value("--effort"), value("--system-prompt")]).to eq(["claude-opus-5-5", "high", "You are rbbot."])
    end

    it "gives the model rbbot's tools over MCP and nothing else of Claude Code's, each variadic flag's value on its own" do
      expect(value("--tools")).to eq("")
      expect(value("--allowedTools")).to eq("mcp__rbbot__*")
      expect(value("--permission-prompts")).to eq("none")
      expect(value("--setting-sources")).to eq("")
      expect(arguments).to include("--strict-mcp-config", "--disable-slash-commands")
      expect(arguments).not_to include("--bare")
      %w[--tools --mcp-config --allowedTools].each do |flag|
        expect(arguments[arguments.index(flag) + 2]).to start_with("--")
      end
    end

    it "starts the bridge to the reply's socket, with a day for a call" do
      expect(JSON.parse(value("--mcp-config"))).to eq("mcpServers" => {"rbbot" => {
        "command" => RbConfig.ruby, "args" => [Rails.root.join("bin/rbbot-mcp-bridge").to_s, "/run/user/1000/overbee/mcp-1.sock"], "timeout" => 86_400_000
      }})
    end

    it "resumes a session when given one" do
      expect(arguments).not_to include("--resume")
      resumed = ClaudeCli.reply_arguments(model: "claude-opus-5-5", effort: "medium", system_prompt: "x", socket: "/s", session_id: "00000000-0000-4000-8000-000000000001")
      expect(value("--resume", resumed)).to eq("00000000-0000-4000-8000-000000000001")
    end
  end

  it "runs a reply with only what it needs of the environment, what turns off context rbbot didn't put there, and Claude Code's compaction" do
    env = ClaudeCli.reply_env("~/.config/claude-personal")
    expect(env.keys).to match_array(%w[HOME USER LANG PATH CLAUDE_CONFIG_DIR DISABLE_AUTOUPDATER
      CLAUDE_CODE_DISABLE_AUTO_MEMORY CLAUDE_CODE_DISABLE_ADVISOR_TOOL CLAUDE_CODE_DISABLE_CLAUDE_MDS DISABLE_AUTO_COMPACT DISABLE_COMPACT])
    expect(env).to include("CLAUDE_CONFIG_DIR" => File.join(Dir.home, ".config/claude-personal"), "CLAUDE_CODE_DISABLE_AUTO_MEMORY" => "1",
      "CLAUDE_CODE_DISABLE_ADVISOR_TOOL" => "1", "CLAUDE_CODE_DISABLE_CLAUDE_MDS" => "1", "DISABLE_AUTO_COMPACT" => "1", "DISABLE_COMPACT" => "1")
  end

  describe ".chat_directory" do
    it "is a chat's own, made if it's missing" do
      root = Dir.mktmpdir("chats")
      allow(Rails.configuration.x).to receive(:claude_chats_dir).and_return(root)
      expect(ClaudeCli.chat_directory(42)).to eq(File.join(root, "42"))
      expect(File.directory?(File.join(root, "42"))).to be(true)
    ensure
      FileUtils.rm_rf(root)
    end

    it "is under ~/.local/share/overbee unless told where" do
      home = Dir.mktmpdir("home")
      allow(Rails.configuration.x).to receive(:claude_chats_dir).and_return(nil)
      allow(Dir).to receive(:home).and_return(home)
      expect(ClaudeCli.chat_directory(7)).to eq(File.join(home, ".local/share/overbee/claude/chats/7"))
    ensure
      FileUtils.rm_rf(home)
    end
  end

  describe ".session_path" do
    it "is in the config directory's projects, under the working directory as Claude Code names it" do
      expect(ClaudeCli.session_path("~/.config/claude-personal", "/home/me/.local/share/over_bee/chats/7", "abc"))
        .to eq(File.join(Dir.home, ".config/claude-personal/projects/-home-me--local-share-over-bee-chats-7/abc.jsonl"))
      # as the real claude named these
      expect(ClaudeCli.project_slug("/home/carl/projects/ds4.nix")).to eq("-home-carl-projects-ds4-nix")
      expect(ClaudeCli.project_slug("/tmp/claude-1000/-home-carl-projects-overbee/ba4a510e/scratchpad/smoke/chats/1"))
        .to eq("-tmp-claude-1000--home-carl-projects-overbee-ba4a510e-scratchpad-smoke-chats-1")
    end

    it "cuts a long slug, with a hash of the path after, as JavaScript computes it" do
      path = "/home/me/#{"a" * 240}/chats/12"
      expect(ClaudeCli.project_slug(path)).to eq("-home-me-#{"a" * 191}-1g9wq6")
    end

    it "resolves the working directory's symlinks, as the system gives claude its directory" do
      Dir.mktmpdir do |dir|
        FileUtils.mkdir_p(File.join(dir, "real/7"))
        File.symlink(File.join(dir, "real"), File.join(dir, "link"))
        expect(ClaudeCli.session_path("/c", File.join(dir, "link/7"), "abc"))
          .to eq("/c/projects/#{ClaudeCli.project_slug(File.realpath(File.join(dir, "real/7")))}/abc.jsonl")
      end
    end
  end

  describe ".usage_limits" do
    it "keeps a rate_limit_event's windows, compactly, with times as ISO 8601" do
      info = JSON.parse(file_fixture("claude/plain.jsonl").readlines.find { |line| line.include?("rate_limit_event") })["rate_limit_info"]
      expect(ClaudeCli.usage_limits(info)).to eq(
        "status" => "allowed", "window" => "five_hour", "resets_at" => "2026-11-18T10:30:00Z",
        "windows" => {
          "five_hour" => {"used" => 0.13, "resets_at" => "2026-11-18T10:30:00Z", "status" => "allowed"},
          "seven_day" => {"used" => 0.35, "resets_at" => "2026-11-22T01:00:00Z", "status" => "allowed"}
        }
      )
    end

    it "passes over what it doesn't know" do
      expect(ClaudeCli.usage_limits({"status" => "allowed", "unifiedWindows" => {"five_hour" => "?", "seven_day" => {"resetsAt" => 1}}}))
        .to eq("status" => "allowed", "windows" => {})
    end
  end

  it "knows its models, which take tools" do
    expect(ClaudeCli::MODELS.map { |model| [model.id, model.name, model.context_length, model.supports_tools] }).to eq([
      ["claude-fable-5-2", "Claude Fable 5.2", 1_000_000, true], ["claude-opus-5-6", "Claude Opus 5.6", 1_000_000, true],
      ["claude-sonnet-5-6", "Claude Sonnet 5.6", 1_000_000, true], ["claude-opus-5-5", "Claude Opus 5.5", 1_000_000, true],
      ["claude-sonnet-5-5", "Claude Sonnet 5.5", 1_000_000, true], ["claude-haiku-5-5", "Claude Haiku 5.5", 1_000_000, true]
    ])
  end

  it "runs claude from PATH unless told where" do
    allow(Rails.configuration.x).to receive(:claude_path).and_return(nil)
    expect(ClaudeCli.binary).to eq("claude")
  end
end
