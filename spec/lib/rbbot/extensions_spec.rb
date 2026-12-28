require "rails_helper"

RSpec.describe Rbbot::Extensions do
  let(:directory) { Pathname(Dir.mktmpdir("rbbot-ext")) }
  let(:context) { Rbbot::Context.new(host: hosts(:local), directory: Dir.home) }

  after { FileUtils.rm_rf(directory) }

  def extension(name, source) = directory.join("#{name}.rb").write(source)

  describe "rbbot's own extensions" do
    let(:extensions) { described_class.all }

    before { allow(described_class).to receive(:directory).and_return(Rails.root.join("lib/rbbot/ext")) }

    it "are each file in lib/rbbot/ext, with their gems and docs" do
      expect(extensions.map(&:name)).to eq(%w[active_support faraday fetch_text open3 pry])
      expect(described_class.gems).to eq([["activesupport", ["~> 8.1"]], ["faraday", ["~> 2.15"]], ["pry", ["~> 0.16"]]])
      expect(described_class.docs).to all(be_present)
      expect(described_class.docs.first).to start_with("ActiveSupport's core extensions and inflections are loaded, so Rails' conveniences")
    end

    it "make a prelude that parses" do
      expect(Prism.parse(described_class.prelude)).to be_success
    end

    it "fit overbee's own bundle's gems" do
      described_class.gems.each do |name, requirements|
        expect(Gem::Requirement.new(*requirements)).to be_satisfied_by(Gem.loaded_specs.fetch(name).version)
      end
    end

    it "are in rbbot-ruby's lock, so it comes with them (nix/rbbot-ruby/)" do
      locked = Bundler::LockfileParser.new(Rails.root.join("nix/rbbot-ruby/Gemfile.lock").read).specs.to_h { [it.name, it.version] }
      described_class.gems.each do |name, requirements|
        expect(locked).to include(name)
        expect(Gem::Requirement.new(*requirements)).to be_satisfied_by(locked[name])
      end
    end
  end

  it "reads docs, with their indented lines, and gems from the leading comments" do
    extension("tools", <<~RUBY)
      # rbbot-gem: json >= 2, < 4
      # rbbot-doc: `helper` helps,
      #   when asked.
      # rbbot-gem: base64
      #
      # rbbot-doc: More help.
      def helper = 1
      # rbbot-doc: not this, after the code starts
    RUBY
    allow(described_class).to receive(:directory).and_return(directory)
    expect(described_class.docs).to eq(["`helper` helps, when asked.", "More help."])
    expect(described_class.gems).to eq([["json", [">= 2", "< 4"]], ["base64", []]])
  end

  it "leaves out an extension that doesn't parse" do
    extension("broken", "def oops(\n")
    extension("fine", "FINE = 1\n")
    allow(described_class).to receive(:directory).and_return(directory)
    expect(described_class.all.map(&:name)).to eq(%w[fine])
  end

  it "loads extensions before a model's script, but not before overbee's own" do
    expect(context.run_ruby(%(puts greet("rbbot"))).stdout).to eq("Hello, rbbot\n")
    script = context.run_ruby(%(puts defined?(greet).inspect), lint: false, approve: false)
    expect(script.stdout).to eq("nil\n")
  end

  it "keeps the script's own line numbers" do
    expect(context.run_ruby("puts __LINE__\nputs __LINE__\n").stdout).to eq("1\n2\n")
  end

  it "skips an extension whose gem isn't there, with a warning, and runs the script" do
    extension("missing", "# rbbot-gem: rbbot-no-such-gem\nrequire \"rbbot_no_such_gem\"\n")
    extension("there", "THERE = 1\n")
    allow(described_class).to receive(:directory).and_return(directory)
    script = context.run_ruby("puts THERE")
    expect(script.stdout).to eq("1\n")
    expect(script.stderr).to start_with("rbbot: the missing extension wasn't loaded: ")
  end

  it "says what the installer couldn't install" do
    allow(SecureRandom).to receive(:hex).with(16).and_return("abc")
    stdout = "Building native extensions. This could take a while...\n" \
      "\nrbbot-result-abc start\n" + %({"installed":[],"failed":{"rbbot-no-such-gem":"not found"}}) + "\nrbbot-result-abc end\n"
    script = Script.new(status: "ran", exit_status: 1, stdout:)
    allow(context).to receive(:run_ruby).and_return(script)
    expect(described_class.install(context, [["rbbot-no-such-gem", []]])).to eq("installed" => [], "error" => "rbbot-no-such-gem: not found")
    expect(context).to have_received(:run_ruby).with(a_string_including(%(__END__\n{"gems":[["rbbot-no-such-gem",[]]],"rbbot_token":"rbbot-result-abc"})),
      tool: "install_gems", lint: false, approve: false)
  end

  it "says when the installer printed no result" do
    script = Script.new(status: "ran", exit_status: 1, stdout: "", stderr: "")
    allow(context).to receive(:run_ruby).and_return(script)
    expect(described_class.install(context, [["rbbot-no-such-gem", []]])).to eq("installed" => [], "error" => "the host's script printed no result")
  end

  it "installs only the gems the host hasn't got, for a process started without a chat" do
    result = described_class.install_missing(hosts(:local), Dir.home, [["json", [">= 1"]]])
    expect(result).to have_attributes(status: :ran, exit_status: 0)
    expect(result.stdout).to include(%(\n{"installed":[],"failed":{}}\n))
    expect(described_class.install_missing(hosts(:local), Dir.home, [])).to be_nil
  end
end
