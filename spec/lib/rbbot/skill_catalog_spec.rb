require "rails_helper"

RSpec.describe Rbbot::SkillCatalog do
  let(:root) { Pathname(Dir.mktmpdir("skills")) }
  let(:project) { root.join("project").tap(&:mkpath) }
  # Each scope's directory: the server's in root, the project's in project
  let(:dirs) do
    {"built_in" => root.join("built_in"), "user" => root.join("home/.agents/skills"), "user_overbee" => root.join("config/overbee/skills"),
     **described_class::PROJECT_DIRECTORIES.transform_values { project.join(it) }}
  end

  after { FileUtils.rm_rf(root) }

  def skill(scope, name, frontmatter = "name: #{name}\ndescription: Does #{name}", body: "# #{name}\n\nThe steps.\n")
    dir = dirs.fetch(scope).join(name)
    FileUtils.mkdir_p(dir)
    File.write(dir.join("SKILL.md"), frontmatter ? "---\n#{frontmatter}\n---\n#{body}" : body)
    dir
  end

  # The project's scopes as the probe lists them, by running SCAN here
  def listings
    lister = Object.new
    lister.instance_eval(described_class::SCAN)
    described_class::PROJECT_DIRECTORIES.keys.to_h { [it, lister.list_skills(dirs[it].to_s)] }
  end

  def catalog = described_class.new(listings, server: dirs.slice(*described_class::SERVER_SCOPES))

  it "finds skills in every scope" do
    described_class::SCOPES.each { |scope| skill(scope, "#{scope.tr("_", "-")}-skill") }
    expect(catalog.names).to eq(%w[built-in-skill user-skill user-overbee-skill project-skill project-overbee-skill project-rbbot-skill])
    expect(catalog["user-overbee-skill"]).to have_attributes(description: "Does user-overbee-skill", scope: "user_overbee",
      dir: dirs["user_overbee"].join("user-overbee-skill").to_s)
    expect(catalog["project-rbbot-skill"]).not_to be_server
  end

  it "lets later scopes override earlier ones by name, and logs it" do
    described_class::SCOPES.each { |scope| skill(scope, "deploy", "name: deploy\ndescription: From #{scope}") }
    expect(Rails.logger).to receive(:info).with(/skill deploy in .* shadows/).exactly(5).times
    expect(catalog.skills.map(&:description)).to eq(["From project_rbbot"])
  end

  it "ignores an older probe's listing of the host's own skills" do
    listing = {"dir" => "/home/me/.agents/skills/old", "frontmatter" => "name: old\ndescription: Old"}
    expect(described_class.new({"user" => [listing]}, server: {}).names).to be_empty
  end

  it "finds the server's own skills in ~/.config/overbee, or under XDG_CONFIG_HOME" do
    allow(ENV).to receive(:[]).and_call_original
    allow(ENV).to receive(:[]).with("XDG_CONFIG_HOME").and_return("", "/etc/xdg-test")
    expect(described_class.default_server_directories).to include("user" => Pathname(Dir.home).join(".agents/skills"),
      "user_overbee" => Pathname(Dir.home).join(".config/overbee/skills"))
    expect(described_class.default_server_directories["user_overbee"]).to eq(Pathname("/etc/xdg-test/overbee/skills"))
  end

  it "skips skills without a description or with broken YAML, saying why" do
    skill("user", "vague", "name: vague")
    skill("user", "broken", "name: [broken")
    skill("user", "bare", nil)
    expect(catalog).to be_empty
    expect(catalog.diagnostics).to contain_exactly(/vague: has no description/, /broken: has frontmatter that isn't YAML/, /bare: has no frontmatter/)
  end

  it "uses a name that doesn't match its directory, with a warning" do
    skill("user", "deploy", "name: ship-it\ndescription: Ships")
    expect(catalog.names).to eq(["ship-it"])
    expect(catalog.diagnostics).to contain_exactly(/its name, ship-it, doesn't match its directory/)
  end

  it "doesn't follow a skill's link to its own directory" do
    dir = skill("user", "loop")
    File.symlink(dir, dir.join("loop"))
    FileUtils.mkdir_p(dir.join("scripts"))
    File.write(dir.join("scripts/run.rb"), "puts 1")
    expect(catalog.names).to eq(["loop"])
    expect(catalog.send(:skill_files, dir.to_s)).to eq(["scripts/run.rb"])
  end

  describe "#activate" do
    let(:context) { Rbbot::Context.new(host: hosts(:local), directory: project.to_s) }

    it "reads a host's skill there, with its body, directory and files" do
      dir = skill("project", "migrate", body: "# Migrate\n\nRun the migrations.\n")
      FileUtils.mkdir_p(dir.join("references"))
      File.write(dir.join("references/notes.md"), "notes")
      content = catalog.activate("migrate", context)
      expect(content).to start_with(%(<skill_content name="migrate">\n# Migrate\n\nRun the migrations.\n\nSkill directory: #{dir}\n))
      expect(content).to include("- references/notes.md\n</skill_content>")
      expect(content).not_to include("description:")
      expect(Script.last.tool).to eq("activate_skill")
    end

    it "reads the server's skills here" do
      skill("built_in", "rbbot-only")
      dir = skill("user_overbee", "mine")
      expect { expect(catalog.activate("rbbot-only", context)).to include("The steps.") }.not_to change(Script, :count)
      expect(catalog.activate("mine", context)).to include("Skill directory: #{dir}\n")
    end

    # A host over SSH, with ssh a stand-in that runs the command line here,
    # as the remote end would, in a home of its own, as the cache is in it
    describe "on another host" do
      let(:home) { root.join("remote").tap(&:mkpath) }
      let(:host) { hosts(:remote) }
      let(:context) { Rbbot::Context.new(host:, directory: project.to_s) }

      around do |example|
        previous = ENV["HOME"]
        ENV["HOME"] = home.to_s
        example.run
      ensure
        ENV["HOME"] = previous
      end

      before do
        ssh = root.join("ssh").to_s
        File.write(ssh, "#!/bin/sh\nshift\nexec sh -c \"$1\"\n")
        File.chmod(0o755, ssh)
        allow(RbbotRuby).to receive(:on).and_return(nil)
        allow(host).to receive(:command) { |*argv| [ssh, "--", Shellwords.join(argv)] }
      end

      def copies = Dir.glob("*", base: home.join(".cache/overbee/skills").to_s)

      it "copies a server's skill's files to the host's cache, once, and gives that directory" do
        dir = skill("user", "browse", body: "# Browse\n\nRun scripts/open.rb.\n")
        FileUtils.mkdir_p(dir.join("scripts"))
        File.write(dir.join("scripts/open.rb"), "puts :open")
        File.chmod(0o755, dir.join("scripts/open.rb"))
        content = catalog.activate("browse", context)
        copy = home.join(".cache/overbee/skills", copies.sole)
        expect(copies.sole).to match(/\Abrowse-\h{12}\z/)
        expect(content).to include("Run scripts/open.rb.\n\nSkill directory: #{copy}\n", "- scripts/open.rb\n</skill_content>")
        expect(File.read(copy.join("scripts/open.rb"))).to eq("puts :open")
        expect(File.executable?(copy.join("scripts/open.rb"))).to be true

        expect(catalog.activate("browse", context)).to eq(content)
        File.write(dir.join("scripts/open.rb"), "puts :changed")
        catalog.activate("browse", context)
        expect(copies.size).to eq(2)
      end

      it "gives a server's skill with no other files without a directory" do
        skill("user", "plain", body: "# Plain\n")
        expect(catalog.activate("plain", context)).to eq(%(<skill_content name="plain">\n# Plain\n</skill_content>\n))
        expect(copies).to be_empty
      end
    end
  end

  describe "the activate_skill tool" do
    let(:context) { Rbbot::Context.new(host: hosts(:local), directory: project.to_s) }

    before do
      skill("user", "deploy")
      allow(context).to receive(:skills).and_return(catalog)
    end

    it "lists the skills in its description, and takes their names" do
      function = Rbbot::Tools.find("activate_skill", context).to_function(context)[:function]
      expect(function[:description]).to include("- deploy: Does deploy")
      expect(function[:parameters]["properties"]["name"]["enum"]).to eq(["deploy"])
    end

    it "doesn't load a skill twice" do
      expect(Rbbot::Tools.call("activate_skill", {"name" => "deploy"}, context)).to include("<skill_content")
      expect(Rbbot::Tools.call("activate_skill", {"name" => "deploy"}, context)).to include("already loaded")
    end
  end
end
