require "rails_helper"
require "support/sign_in_helpers"

RSpec.describe "the settings page's Context section", type: :request do
  def page
    get "/settings"
    Nokogiri::HTML(response.body)
  end

  def toggle(kind, name) = page.at_css("input[type=checkbox][aria-label='#{name} #{kind}']")

  def switch(kind, name, enabled)
    patch "/context_toggles", params: {kind:, name:, enabled: enabled ? "1" : "0"}, as: :turbo_stream
  end

  it "lists the skill and extension directories, and every skill, extension and tool, on" do
    sign_in
    body = page.at_css("#context")
    expect(body.css("code.badge").map(&:text)).to include("lib/rbbot/skills", "<project>/.agents/skills", "<project>/.overbee/skills", "<project>/.rbbot/skills", "spec/fixtures/rbbot/ext")
    expect(toggle("extension", "greeting")["checked"]).to be_present
    Rbbot::Tools.all.each { |tool| expect(toggle("tool", tool.name)["checked"]).to be_present }
  end

  it "lists the skills chats found on their hosts" do
    sign_in
    skills = {"project" => [{"dir" => "/srv/app/.agents/skills/deploy", "frontmatter" => "name: deploy\ndescription: Ships it"}]}
    hosts(:local).projects.create!(key: "app", directory: "/srv/app").chats.create!(environment: {"skills" => skills})
    item = page.at_css("#context-skill-deploy")
    expect(item.text).to include("deploy", "Ships it", "/srv/app/.agents/skills/deploy")
    expect(toggle("skill", "deploy")["checked"]).to be_present
  end

  it "turns one off and on again" do
    sign_in
    switch("tool", "search_history", false)
    expect(response).to have_http_status(:ok)
    expect(ContextToggle.disabled(:tool)).to eq(Set["search_history"])
    expect(toggle("tool", "search_history")["checked"]).to be_nil

    switch("tool", "search_history", false)
    expect(ContextToggle.count).to eq(1)

    switch("tool", "search_history", true)
    expect(ContextToggle.count).to eq(0)
    expect(toggle("tool", "search_history")["checked"]).to be_present
  end

  it "refuses a kind it doesn't know" do
    sign_in
    switch("widget", "x", false)
    expect(response).to have_http_status(:unprocessable_content)
    expect(ContextToggle.count).to eq(0)
  end

  it "requires signing in" do
    switch("tool", "search_history", false)
    expect(response).to redirect_to(sign_in_url)
  end

  it "sets how every model's scripts are linted, informational by default" do
    sign_in
    picker = page.at_css("#linting [role=group][aria-label=Linting]")
    expect(picker.at_css("button[aria-pressed=true]")["value"]).to eq("informational")

    patch "/lint_mode", params: {id: "blocking"}
    expect(response).to redirect_to("/settings#linting")
    expect(Setting.lint_mode).to eq("blocking")
    expect(page.at_css("#linting button[aria-pressed=true]")["value"]).to eq("blocking")
    expect(page.at_css("#linting").text).to include(Rbbot::LintMode::HINTS["blocking"])

    patch "/lint_mode", params: {id: "strict"}
    expect(response).to have_http_status(:unprocessable_content)
    expect(Setting.lint_mode).to eq("blocking")
  end

  it "sets how many agents a chat's model can have working at once, 4 by default" do
    sign_in
    expect(page.at_css("#agents button[aria-pressed=true]")["value"]).to eq("4")

    patch "/agent_limit", params: {id: "2"}
    expect(response).to redirect_to("/settings#agents")
    expect(Setting.agent_limit).to eq(2)
    expect(page.at_css("#agents button[aria-pressed=true]")["value"]).to eq("2")

    patch "/agent_limit", params: {id: "50"}
    expect(response).to have_http_status(:unprocessable_content)
    expect(Setting.agent_limit).to eq(2)
  end

  it "previews what the default model's lint mode tells it" do
    sign_in
    hosts(:local).projects.create!(key: "app", directory: Dir.tmpdir, accessed_at: Time.current)
    Setting.lint_mode = "disabled"
    get "/settings/context"
    tool = Nokogiri::HTML(response.body).at_css("#piece-tool-execute_ruby pre").text
    expect(tool).not_to include("standardrb")

    Setting.lint_mode = "blocking"
    get "/settings/context"
    tool = Nokogiri::HTML(response.body).at_css("#piece-tool-execute_ruby pre").text
    expect(tool).to include("for you to fix and send the script again")
  end

  it "links to a preview of what a new chat in the last opened project is given, its JSON pretty printed" do
    sign_in
    expect(page.at_css("#context a[href='/settings/context']").text).to include("Preview Context")
    project = hosts(:local).projects.create!(key: "app", directory: Dir.tmpdir, accessed_at: Time.current)
    ContextToggle.set(:tool, "search_history", false)

    get "/settings/context"
    preview = Nokogiri::HTML(response.body)
    expect(preview.at_css("select#project option[selected]")["value"]).to eq(project.id.to_s)
    expect(preview.css("summary .font-mono").map(&:text)).to include("instructions", "environment", "tool execute_ruby")
    expect(preview.css("summary .font-mono").map(&:text)).not_to include("tool search_history")
    tool = preview.at_css("#piece-tool-read_file pre").text
    expect(tool).to start_with(%({\n  "name": "read_file",))
    raw = Rbbot::SystemPrompt.new(Rbbot::Context.new(host: hosts(:local), directory: Dir.tmpdir)).tools.find { it[:name] == "read_file" }
    expect(preview.at_css("#piece-tool-read_file summary").text).to include("#{JSON.generate(raw).size.to_fs(:delimited)} chars")
    expect(preview.css("nav[aria-label='Sections'] a").map { it["href"] }).to eq(%w[#chat #compaction #summarization])
    expect(preview.at_css("#chat #piece-instructions")).to be_present
    expect(preview.at_css("#compaction-prompt pre").text).to start_with(Compaction::PROMPT.lines.first.chomp)
    expect(preview.at_css("#compaction-context pre").text).to include("<compacted_context>")
    expect(preview.at_css("#compaction-carry-on pre").text).to start_with(Chat::SENT_BY_OVERBEE).and include("<my_last_message>")
    expect(preview.at_css("#compaction").text).to include("compacted by itself")
    expect(preview.at_css("#summarization-system pre").text).to eq(ChatTitle::SYSTEM_PROMPT)
    expect(preview.at_css("#summarization-prompt pre").text).to include("<conversation>", "#{project.name}'s")
  end

  it "previews nothing when there are no projects" do
    sign_in
    get "/settings/context"
    expect(response.body).to include("There are no projects yet")
    expect(Nokogiri::HTML(response.body).at_css("#compaction-prompt")).to be_present
  end
end
