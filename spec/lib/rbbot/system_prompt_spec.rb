require "rails_helper"

RSpec.describe Rbbot::SystemPrompt do
  let(:environment) do
    { "hostname" => "local", "os" => "Linux", "kernel" => "6.1", "ruby" => "ruby 4", "user" => "carl", "home" => "/home/carl",
      "directory" => "/src/app", "time" => "now",
      "skills" => { "user" => [{ "dir" => "/home/carl/.agents/skills/deploy", "frontmatter" => "name: deploy\ndescription: Deploys the app" }] } }
  end
  let(:context) { Rbbot::Context.new(host: hosts(:local), directory: "/src/app").tap { it.environment = environment } }

  subject(:prompt) { described_class.new(context) }

  it "is rbbot's instructions from instructions.md, then the environment, then the skills" do
    expect(prompt.instructions).to start_with(Rails.root.join("lib/rbbot/instructions.md").read)
      .and include("## Environment\n\n- Host: local, Linux (6.1)", "## Skills\n\nLoad one with activate_skill")
  end

  it "has each piece with where it comes from, the skills within the catalog and the extensions within execute_ruby" do
    pieces = prompt.pieces.index_by(&:name)
    expect(pieces.keys).to start_with("instructions", "environment", "skills")
    expect(pieces.keys).to include("tool execute_ruby", "tool read_file", "tool edit_file")
    expect(pieces["instructions"]).to have_attributes(source: "lib/rbbot/instructions.md")
    expect(prompt.pieces.filter_map(&:source).reject { it.start_with?("/") }).to all(satisfy { Rails.root.join(it).exist? })
    expect(pieces["skills"].pieces.sole).to have_attributes(name: "deploy", text: "- deploy: Deploys the app", source: "/home/carl/.agents/skills/deploy")

    skills = pieces["skills"].pieces
    expect(skills.map(&:name)).to eq(context.skills.names)
    expect(skills).to all(satisfy { pieces["skills"].text.include?(it.text) })

    extension = pieces["tool execute_ruby"].pieces.sole
    expect(extension).to have_attributes(name: "extension greeting", text: "- `greet(name)` says hello.", source: "spec/fixtures/rbbot/ext/greeting.rb")
    expect(pieces["tool execute_ruby"].text).to include(extension.text.to_json[1..-2])
  end

  it "shows a tool as the JSON it's sent as, unescaped, and joins to the instructions" do
    tool = JSON.parse(prompt.pieces.find { it.name == "tool read_file" }.text)
    expect(tool).to eq(prompt.tools.find { it[:name] == "read_file" }.deep_stringify_keys)
    top = prompt.pieces.reject { it.name.start_with?("tool ") }
    expect(top.map(&:text).join("\n")).to eq(prompt.instructions)
    expect(prompt.to_h[:pieces].first).to include(name: "instructions", chars: prompt.pieces.first.text.size)
  end
end
