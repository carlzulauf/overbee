require "rails_helper"

RSpec.describe Rbbot::SystemPrompt do
  let(:environment) do
    {"hostname" => "local", "os" => "Linux", "kernel" => "6.1", "ruby" => "ruby 4", "user" => "carl", "home" => "/home/carl",
     "directory" => "/src/app", "time" => "now",
     "skills" => {"project" => [{"dir" => "/home/carl/.agents/skills/deploy", "frontmatter" => "name: deploy\ndescription: Deploys the app"}]}}
  end
  let(:context) { Rbbot::Context.new(host: hosts(:local), directory: "/src/app").tap { it.environment = environment } }

  subject(:prompt) { described_class.new(context) }

  it "is rbbot's instructions from instructions.md.erb, then the environment, then the skills" do
    expect(prompt.instructions).to start_with("You are rbbot")
      .and include("- Use read_file to read a file and edit_file to change one", "## Environment\n\n- Host: local, Linux (6.1)", "## Skills\n\nLoad one with activate_skill")
    expect(prompt.instructions).not_to include("<%", "mcp__")
  end

  it "names the tools as Claude Code does, for a Claude chat, in the instructions and the tools' descriptions" do
    context.claude = true
    expect(prompt.instructions).to include("- Do things with the mcp__rbbot__execute_ruby tool", "Use mcp__rbbot__read_file to read a file",
      "Load one with mcp__rbbot__activate_skill")
    expect(prompt.instructions.scan(/(?<!mcp__rbbot__)\b(?:read_file|edit_file|execute_ruby|search_scripts)\b/)).to be_empty
    tools = prompt.tools.index_by { it[:name] }
    expect(tools["search_scripts"][:description]).to include("run with mcp__rbbot__execute_ruby")
    expect(tools["read_file"][:name]).to eq("read_file")
  end

  it "tells the model its scripts share a process that keeps what they define, unless they don't" do
    expect(prompt.tools.find { it[:name] == "execute_ruby" }[:description]).to include("Scripts run in this chat's own Ruby process", "Execute.shared")
    context.resident = false
    expect(prompt.tools.find { it[:name] == "execute_ruby" }[:description]).not_to include("Ruby process")
  end

  it "says when the chat's Ruby process is gone, so the model loads what it needs again" do
    project = hosts(:local).projects.create!(key: "app", directory: "/src/app")
    server = ModelServer.new(name: "frix", base_url: "http://frix:11434/v1", kind: "ollama").tap { it.save!(validate: false) }
    chat = project.chats.create!(llm_model: server.llm_models.create!(model_id: "qwen3:30b", enabled: true))
    in_chat = Rbbot::Context.new(host: hosts(:local), directory: "/src/app", chat:).tap { it.environment = environment }
    gone = "- Ruby process: this chat's is gone"
    expect(described_class.new(in_chat).instructions).not_to include(gone)
    process = RubyProcess.create!(host: hosts(:local), project:, chat:, name: "chat-#{chat.id}", started_at: Time.current, pid: 1)
    expect(described_class.new(in_chat).instructions).not_to include(gone)
    process.update!(status: "gone")
    expect(described_class.new(in_chat).instructions).to include("- Time: now\n#{gone}")
  end

  it "has each piece with where it comes from, the skills within the catalog and the extensions within execute_ruby" do
    pieces = prompt.pieces.index_by(&:name)
    expect(pieces.keys).to start_with("instructions", "environment", "skills")
    expect(pieces.keys).to include("tool execute_ruby", "tool read_file", "tool edit_file")
    expect(pieces["instructions"]).to have_attributes(source: "lib/rbbot/instructions.md.erb")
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
