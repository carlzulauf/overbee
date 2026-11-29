require "rails_helper"

# Turning skills, extensions and tools off keeps them from chats
RSpec.describe ContextToggle do
  let(:directory) { Dir.mktmpdir("rbbot") }
  let(:context) { Rbbot::Context.new(host: hosts(:local), directory:) }

  after { FileUtils.rm_rf(directory) }

  it "keeps a tool from the chat" do
    expect(Rbbot::Tools.available(context).map(&:name)).to include("search_scripts")
    described_class.set(:tool, "search_scripts", false)
    expect(Rbbot::Tools.available(context).map(&:name)).not_to include("search_scripts")
    expect(Rbbot::Tools.call("search_scripts", {"query" => "x"}, context)).to start_with("Error: there's no tool named")
  end

  it "keeps an extension from the prelude and execute_ruby's description" do
    expect(Rbbot::Extensions.prelude).to include("greeting.rb")
    described_class.set(:extension, "greeting", false)
    expect(Rbbot::Extensions.prelude).to be_nil
    expect(Rbbot::Extensions.docs).to be_empty
    expect(Rbbot::Extensions.all.map(&:name)).to eq(["greeting"])
  end

  it "keeps a skill from the catalog, wherever it's from" do
    listings = {"project_rbbot" => [{"dir" => "/srv/app/.rbbot/skills/deploy", "frontmatter" => "name: deploy\ndescription: Ships it"}],
                "project" => [{"dir" => "/srv/app/.agents/skills/deploy", "frontmatter" => "name: deploy\ndescription: Ships this"},
                  {"dir" => "/srv/app/.agents/skills/test", "frontmatter" => "name: test\ndescription: Tests it"}]}
    context.environment = {"skills" => listings}
    described_class.set(:skill, "deploy", false)
    expect(context.skills.names).to eq(["test"])
  end

  it "turns back on" do
    described_class.set(:tool, "read_file", false)
    described_class.set(:tool, "read_file", true)
    expect(described_class.enabled?(:tool, "read_file")).to be(true)
    expect(described_class.count).to eq(0)
  end
end
