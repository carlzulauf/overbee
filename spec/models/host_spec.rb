require "rails_helper"

RSpec.describe Host do
  it "keeps the app's own environment away from what it starts" do
    env = { "BUNDLE_GEMFILE" => "/x", "RUBYOPT" => "-r/x", "RAILS_MASTER_KEY" => "secret", "GEM_HOME" => "/x" }
    stub_const("ENV", ENV.to_h.merge(env))
    expect(Host.child_env.keys & env.keys).to be_empty
  end

  it "drops the dev shell from PATH" do
    stub_const("ENV", ENV.to_h.merge("PATH" => "/nix/store/abc-ruby/bin:#{Rails.root}/bin:/opt/keep"))
    expect(Host.child_path.split(":")).to include("/opt/keep")
    expect(Host.child_path).not_to include("/nix/store/")
  end

  it "shell-quotes commands for SSH" do
    host = Host.new(name: "remote", ssh: "carl@remote")
    expect(host.attach_command("my session")).to include("carl@remote", "--", "tmux -u attach -t \\=my\\ session")
    expect(host.attach_command("x")).to include("-tt")
  end

  it "attaches locally with argv" do
    expect(Host.new(name: "local").attach_command("a")).to eq(%w(tmux -u attach -t =a))
  end

  describe "#projects" do
    it "never hands a concurrent request an unfinished cache" do
      host = Host.new(name: "local")
      reading, finish = Queue.new, Queue.new
      allow(host).to receive(:run) do
        reading << true
        finish.pop
        Host::Result.new("[]", true)
      end

      first = Thread.new { host.projects }
      reading.pop
      second = Thread.new { host.projects }
      reading.pop(timeout: 1)
      2.times { finish << true }

      expect([first.value, second.value]).to eq([[], []])
    end
  end
end

RSpec.describe Host, "seeding" do
  it "copies config/hosts.yml into an empty table, and only then" do
    Host.delete_all
    Host.seed!
    expect(Host.ordered.pluck(:name, :ssh)).to eq([["local", nil], ["remote", "carl@remote"]])

    Host.find_by(name: "remote").destroy
    Host.seed!
    expect(Host.pluck(:name)).to eq(%w(local))
  end
end
