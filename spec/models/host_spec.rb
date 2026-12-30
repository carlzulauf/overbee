require "rails_helper"

RSpec.describe Host do
  it "keeps the app's own environment away from what it starts" do
    env = {"BUNDLE_GEMFILE" => "/x", "RUBYOPT" => "-r/x", "RAILS_MASTER_KEY" => "secret", "GEM_HOME" => "/x"}
    stub_const("ENV", ENV.to_h.merge(env))
    expect(Host.child_env.keys & env.keys).to be_empty
  end

  it "drops the dev shell from PATH" do
    stub_const("ENV", ENV.to_h.merge("PATH" => "/nix/store/abc-ruby/bin:#{Rails.root}/bin:/opt/keep"))
    expect(Host.child_path.split(":")).to include("/opt/keep")
    expect(Host.child_path).not_to include("/nix/store/")
  end

  it "falls back on the package's tools, after the machine's own" do
    stub_const("ENV", ENV.to_h.merge("PATH" => "/opt/keep", "OVERBEE_TOOLS" => "/nix/store/abc-overbee-tools/bin"))
    expect(Host.child_path.split(":").last(2)).to eq(%w[/opt/keep /nix/store/abc-overbee-tools/bin])
  end

  it "runs tproj from rbbot-ruby once it's on the host, and the host's own until then" do
    host = Host.new(name: "remote", ssh: "carl@remote")
    allow(RbbotRuby).to receive(:on).with(host, wait: false).and_return(nil, "/nix/store/abc-rbbot-ruby")
    expect(host.tproj).to eq(%w[tproj])
    expect(host.tproj).to eq(%w[/nix/store/abc-rbbot-ruby/bin/tproj])
  end

  it "shell-quotes commands for SSH" do
    host = Host.new(name: "remote", ssh: "carl@remote")
    expect(host.attach_command("my session")).to include("carl@remote", "--", "tmux -u attach -t \\=my\\ session")
    expect(host.attach_command("x")).to include("-tt")
  end

  it "attaches locally with argv" do
    expect(Host.new(name: "local").attach_command("a")).to eq(%w[tmux -u attach -t =a])
  end

  describe "#expand_path" do
    let(:host) { Host.new(name: "local").tap { |host| allow(host).to receive(:home).and_return("/home/carl") } }

    it "puts ~ and relative paths under the home directory" do
      expect(host.expand_path("~/projects/overbee")).to eq("/home/carl/projects/overbee")
      expect(host.expand_path("projects/overbee")).to eq("/home/carl/projects/overbee")
      expect(host.expand_path(" projects/overbee ")).to eq("/home/carl/projects/overbee")
      expect(host.expand_path("~")).to eq("/home/carl")
      expect(host.expand_path("~/")).to eq("/home/carl")
    end

    it "leaves absolute paths alone, and blank ones out" do
      expect(host.expand_path("/home/carl/projects/overbee")).to eq("/home/carl/projects/overbee")
      expect(host.expand_path("  ")).to be_nil
      expect(host.expand_path(nil)).to be_nil
    end

    it "leaves the path as typed when the home directory isn't known" do
      allow(host).to receive(:home).and_return(nil)
      expect(host.expand_path("~/projects")).to eq("~/projects")
    end

    it "asks a remote host for its home directory, once" do
      remote = Host.new(name: "remote", ssh: "carl@remote")
      expect(remote).to receive(:run).with("printenv", "HOME").once.and_return(Host::Result.new("/home/carl\n", true))
      2.times { expect(remote.expand_path("projects")).to eq("/home/carl/projects") }
    end

    it "asks a remote host that doesn't answer once, marking it offline, until it's back" do
      Host.offline_until.delete("down")
      first, second = Array.new(2) { Host.new(name: "down", ssh: "carl@down") }
      expect(first).to receive(:run).with("printenv", "HOME").once.and_return(Host::Result.new("", false))
      expect(second).not_to receive(:run)
      expect(first.expand_path("projects")).to eq("projects")
      expect(first).to be_offline
      expect(second.expand_path("projects")).to eq("projects")
    ensure
      Host.offline_until.delete("down")
    end

    it "uses this machine's home directory locally" do
      expect(Host.new(name: "local").home).to eq(Dir.home)
    end
  end

  describe "#display_path" do
    let(:host) { Host.new(name: "remote", ssh: "carl@remote") }

    before { allow(host).to receive(:home).and_return("/home/carl") }

    it "shows a path under the home directory with ~" do
      expect(host.display_path("/home/carl/projects")).to eq("~/projects")
      expect(host.display_path("/home/carl")).to eq("~")
    end

    it "leaves other paths as they are" do
      expect(host.display_path("/home/carlos/projects")).to eq("/home/carlos/projects")
      expect(host.display_path("/srv/app")).to eq("/srv/app")
    end

    it "leaves a path as it is when the home directory can't be found" do
      allow(host).to receive(:home).and_return(nil)
      expect(host.display_path("/home/carl/projects")).to eq("/home/carl/projects")
    end
  end

  describe "#tproj_projects" do
    it "never hands a concurrent request an unfinished cache" do
      host = Host.new(name: "local")
      reading, finish = Queue.new, Queue.new
      allow(host).to receive(:run) do
        reading << true
        finish.pop
        Host::Result.new("[]", true)
      end

      first = Thread.new { host.tproj_projects }
      reading.pop
      second = Thread.new { host.tproj_projects }
      reading.pop(timeout: 1)
      2.times { finish << true }

      expect([first.value, second.value]).to eq([[], []])
    end
  end
end

RSpec.describe Host, "seeding" do
  it "starts an empty table with this machine, by its short hostname, and leaves one with hosts alone" do
    Host.delete_all
    Host.ensure_this_machine!(hostname: "enix.example.com")
    expect(Host.ordered.pluck(:name, :ssh)).to eq([["enix", nil]])

    Host.forget_this_machine_ensured
    Host.create!(name: "remote", ssh: "carl@remote")
    Host.find_by(name: "enix").destroy
    Host.ensure_this_machine!(hostname: "enix")
    expect(Host.pluck(:name)).to eq(%w[remote])
  end

  it "names this machine local when its hostname won't do as a name" do
    Host.delete_all
    Host.ensure_this_machine!(hostname: "-odd")
    expect(Host.pluck(:name)).to eq(%w[local])
  end

  describe "#move!" do
    it "places a new machine last, and swaps one with its enabled neighbor, past the disabled ones" do
      frix = Host.create!(name: "frix", ssh: "carl@frix")
      nax = Host.create!(name: "nax", ssh: "carl@nax")
      expect(Host.ordered.pluck(:name)).to eq(%w[local remote frix nax])

      frix.update!(enabled: false)
      nax.move!(-1)
      expect(Host.ordered.pluck(:name)).to eq(%w[local nax frix remote])
      expect(Host.enabled.pluck(:name)).to eq(%w[local nax remote])

      frix.update!(enabled: true)
      expect(Host.enabled.pluck(:name)).to eq(%w[local nax frix remote])
    end

    it "leaves the first where it is going up, and the last going down" do
      hosts(:local).move!(-1)
      hosts(:remote).move!(1)
      expect(Host.ordered.pluck(:name)).to eq(%w[local remote])
    end
  end

  describe ".for_cli" do
    it "finds the CLI's machine by name, ignoring case and domain, or by SSH target, or as overbee's own" do
      expect(Host.for_cli("REMOTE.tailnet.ts.net")).to eq(hosts(:remote))
      hosts(:remote).update!(name: "box")
      expect(Host.for_cli("remote")).to eq(hosts(:remote))
      expect(Host.for_cli("nax", own: "nax.lan")).to eq(hosts(:local))
      expect(Host.for_cli("frix", own: "nax")).to be_nil
      hosts(:remote).update!(enabled: false)
      expect(Host.for_cli("remote")).to be_nil
    end
  end
end
