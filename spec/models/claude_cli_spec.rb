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
      expect(call["argv"]).to eq(%w(auth status --json))
      expect(call["env"].keys).to match_array(%w(HOME USER LANG PATH CLAUDE_CONFIG_DIR DISABLE_AUTOUPDATER))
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

  it "knows its models, which take tools" do
    expect(ClaudeCli::MODELS.map { |model| [model.id, model.name, model.context_length, model.supports_tools] }).to eq([
      ["claude-opus-5-5", "Claude Opus 5.5", 1_000_000, true], ["claude-sonnet-5-5", "Claude Sonnet 5.5", 1_000_000, true],
    ])
  end

  it "runs claude from PATH unless told where" do
    allow(Rails.configuration.x).to receive(:claude_path).and_return(nil)
    expect(ClaudeCli.binary).to eq("claude")
  end
end
