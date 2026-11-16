require "rails_helper"

RSpec.describe Rbbot::SkillCatalog do
  let(:root) { Pathname(Dir.mktmpdir("skills")) }
  let(:built_in) { root.join("built_in") }
  let(:home) { root.join("home") }
  let(:project) { root.join("project").tap(&:mkpath) }

  after { FileUtils.rm_rf(root) }

  def skill(base, name, frontmatter = "name: #{name}\ndescription: Does #{name}", body: "# #{name}\n\nThe steps.\n")
    dir = base.join(".agents/skills", name)
    dir = base.join(name) if base == built_in
    FileUtils.mkdir_p(dir)
    File.write(dir.join("SKILL.md"), frontmatter ? "---\n#{frontmatter}\n---\n#{body}" : body)
    dir
  end

  # The host's scopes as the probe lists them, by running SCAN here
  def listings
    lister = Object.new
    lister.instance_eval(described_class::SCAN)
    {"user" => lister.list_skills(home.join(".agents/skills").to_s), "project" => lister.list_skills(project.join(".agents/skills").to_s)}
  end

  def catalog = described_class.new(listings, built_in:)

  it "finds skills in every scope" do
    skill(built_in, "rbbot-only")
    skill(home, "deploy")
    skill(project, "migrate")
    expect(catalog.names).to eq(%w[rbbot-only deploy migrate])
    expect(catalog["deploy"]).to have_attributes(description: "Does deploy", scope: "user", dir: home.join(".agents/skills/deploy").to_s)
  end

  it "lets later scopes override earlier ones by name, and logs it" do
    skill(built_in, "deploy", "name: deploy\ndescription: Built in")
    skill(home, "deploy", "name: deploy\ndescription: Mine")
    skill(project, "deploy", "name: deploy\ndescription: The project's")
    expect(Rails.logger).to receive(:info).with(/skill deploy in .* shadows/).twice
    expect(catalog.skills.map(&:description)).to eq(["The project's"])
  end

  it "skips skills without a description or with broken YAML, saying why" do
    skill(home, "vague", "name: vague")
    skill(home, "broken", "name: [broken")
    skill(home, "bare", nil)
    expect(catalog).to be_empty
    expect(catalog.diagnostics).to contain_exactly(/vague: has no description/, /broken: has frontmatter that isn't YAML/, /bare: has no frontmatter/)
  end

  it "uses a name that doesn't match its directory, with a warning" do
    skill(home, "deploy", "name: ship-it\ndescription: Ships")
    expect(catalog.names).to eq(["ship-it"])
    expect(catalog.diagnostics).to contain_exactly(/its name, ship-it, doesn't match its directory/)
  end

  it "doesn't follow a skill's link to its own directory" do
    dir = skill(home, "loop")
    File.symlink(dir, dir.join("loop"))
    FileUtils.mkdir_p(dir.join("scripts"))
    File.write(dir.join("scripts/run.rb"), "puts 1")
    expect(catalog.names).to eq(["loop"])
    expect(catalog.send(:skill_files, dir.to_s)).to eq(["scripts/run.rb"])
  end

  describe "#activate" do
    let(:context) { Rbbot::Context.new(host: hosts(:local), directory: project.to_s) }

    it "reads a host's skill there, with its body, directory and files" do
      dir = skill(project, "migrate", body: "# Migrate\n\nRun the migrations.\n")
      FileUtils.mkdir_p(dir.join("references"))
      File.write(dir.join("references/notes.md"), "notes")
      content = catalog.activate("migrate", context)
      expect(content).to start_with(%(<skill_content name="migrate">\n# Migrate\n\nRun the migrations.\n\nSkill directory: #{dir}\n))
      expect(content).to include("- references/notes.md\n</skill_content>")
      expect(content).not_to include("description:")
      expect(Script.last.tool).to eq("activate_skill")
    end

    it "reads a built-in skill here" do
      skill(built_in, "rbbot-only")
      expect { expect(catalog.activate("rbbot-only", context)).to include("The steps.") }.not_to change(Script, :count)
    end
  end

  describe "the activate_skill tool" do
    let(:context) { Rbbot::Context.new(host: hosts(:local), directory: project.to_s) }

    before do
      skill(home, "deploy")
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
