require "rails_helper"

RSpec.describe ToolCallComponent, type: :component do
  let(:project) { hosts(:local).projects.create!(key: "app", directory: "/src/app") }
  let(:chat) { project.chats.create! }
  let(:message) { chat.messages.create!(role: "assistant") }

  def call(name, arguments, **attributes)
    message.tool_calls.create!(call_id: "c#{ToolCall.count}", name:, arguments:, status: "done", **attributes)
  end

  def script(tool_call, **attributes)
    Script.create!(chat:, tool_call:, tool: tool_call.name, source: tool_call.arguments["code"].to_s, host_name: "local", directory: "/src/app", **attributes)
  end

  def render_call(tool_call, **options)
    render_inline(described_class.new(tool_call: tool_call.reload, **options))
  end

  it "sums up execute_ruby by its script's first line, exit status and time, collapsed" do
    tool_call = call("execute_ruby", {"code" => "\n# Count them\nputs Dir.children('.').size\n"})
    script(tool_call, status: "ran", exit_status: 0, duration: 0.4213, stdout: "12\n")
    page = render_call(tool_call)

    details = page.at_css("details.tool-call")
    expect(details["id"]).to eq("tool_call_#{tool_call.id}")
    expect(details.key?("open")).to be(false)
    expect(details.at_css("summary").text.squish).to eq("execute_ruby # Count them 0.42s exit 0")
    expect(details.at_css("summary .badge")["class"]).to include("badge-success")
    expect(details.at_css("pre.highlight .nb").text).to eq("puts")
    expect(details.at_css("pre.tool-output").text).to eq("12\n")
  end

  it "shows a script's value, what it defined in its chat's Ruby process, and the process's note" do
    tool_call = call("execute_ruby", {"code" => "rows = load\nrows.size"})
    script(tool_call, status: "ran", exit_status: 0, duration: 0.1, value: "42",
      definitions: {"locals" => ["rows"], "methods" => ["load", "save"]}, note: "This script started the chat's Ruby process.")
    page = render_call(tool_call)

    expect(page.text).not_to include("No output")
    expect(page.at_css("pre[data-value]").text).to eq("=> 42")
    expect(page.at_css("[data-definitions]").text).to eq("Defined locals rows; methods load, save")
    expect(page.text).to include("This script started the chat's Ruby process.")
  end

  it "shows the linter's warnings, and a failing exit with stderr" do
    tool_call = call("execute_ruby", {"code" => "puts 'x'"})
    lint = Rbbot::Lint.check("puts 'x'")
    script(tool_call, status: "ran", exit_status: 1, duration: 12.6, source_run: "puts 'x'", lint: lint.to_h, stderr: "boom")
    page = render_call(tool_call)

    expect(page.at_css("summary").text.squish).to end_with("13s exit 1")
    expect(page.at_css("summary .badge")["class"]).to include("badge-error")
    expect(page.css("h3").map(&:text)).to eq(["Script", "Lint warnings", "Output"])
    expect(page.css("li").map(&:text)).to include(a_string_starting_with("line 1: Style/StringLiterals: "))
    expect(page.at_css("pre.tool-output .text-error").text).to eq("boom")
  end

  it "still shows an old script's autocorrections as a diff" do
    tool_call = call("execute_ruby", {"code" => "puts 'x'"})
    lint = {source: "puts 'x'\n", corrected: %(puts "x"\n), syntax_errors: [], offenses: [], advice: [], duration: 0.01}
    script(tool_call, status: "ran", exit_status: 0, source_run: %(puts "x"\n), lint:)
    page = render_call(tool_call)

    expect(page.css("h3").map(&:text)).to include("Autocorrected")
    expect(page.css("pre.highlight .gd").map(&:text).join).to include("-puts 'x'")
    expect(page.css("pre.highlight .gi").map(&:text).join).to include(%(+puts "x"))
  end

  it "says a syntax error stopped a script" do
    tool_call = call("execute_ruby", {"code" => "def ("}, result: "The script wasn't run.")
    script(tool_call, status: "rejected", lint: Rbbot::Lint.check("def (").to_h)
    page = render_call(tool_call)
    expect(page.at_css("summary .badge").text).to eq("syntax error")
    expect(page.text).to include("Syntax errors, so it didn't run")
  end

  it "shows a running script's output so far" do
    tool_call = call("execute_ruby", {"code" => "puts 1"}, status: "running")
    page = render_call(tool_call, live_output: "1\n")
    expect(page.at_css("summary .loading")).to be_present
    expect(page.at_css("pre.tool-output[data-live]").text).to eq("1\n")
  end

  it "is open while it waits on me, with the question and Run and Reject" do
    tool_call = call("execute_ruby", {"code" => "puts 1"}, status: "waiting", question: "Run this script?\n\n```ruby\nputs 1\n```")
    page = render_call(tool_call)

    details = page.at_css("details")
    expect(details.key?("open")).to be(true)
    expect(details["data-status"]).to eq("waiting")
    expect(details.at_css("summary .badge").text).to eq("needs approval")
    expect(details.at_css(".markdown pre.highlight")).to be_present
    expect(details.css(".approval form").map { |form| form["action"] }).to eq([
      "/hosts/local/projects/app/chats/#{chat.id}/tool_calls/#{tool_call.id}/approve",
      "/hosts/local/projects/app/chats/#{chat.id}/tool_calls/#{tool_call.id}/reject"
    ])

    tool_call.update!(decision: "run")
    page = render_call(tool_call)
    expect(page.at_css("details").key?("open")).to be(false)
    expect(page.text).to include("Approved, waiting for the rest")
  end

  it "shows edit_file's diff" do
    tool_call = call("edit_file", {"path" => "a.rb", "old_string" => "1", "new_string" => "2"}, result: "--- a/a.rb\n+++ b/a.rb\n@@ -1 +1 @@\n-1\n+2\n")
    page = render_call(tool_call)
    expect(page.at_css("summary").text.squish).to eq("edit_file a.rb")
    expect(page.css("pre.highlight .gi").map(&:text)).to include("+2\n")
  end

  it "shows another tool's arguments and what it returned, and says when it was rejected" do
    tool_call = call("read_file", {"path" => "a.rb", "offset" => 3}, result: "3: x", decision: "reject", reason: "Not that one")
    page = render_call(tool_call)
    expect(page.at_css("summary").text.squish).to eq("read_file a.rb")
    expect(page.at_css("pre.highlight").text).to include(%("offset": 3))
    expect(page.at_css("pre.tool-output").text).to eq("3: x")
    expect(page.text).to include("Rejected: Not that one")
  end

  it "sums up search_history's search, the entry it read, or the chat it paged through" do
    summary = ->(arguments) { render_call(call("search_history", arguments)).at_css("summary").text.squish }
    expect(summary.call({"query" => "deploy nax", "projects" => ["all"]})).to eq("search_history deploy nax in all")
    expect(summary.call({"id" => "script:812"})).to eq("search_history script:812")
    expect(summary.call({"chat" => "fix-it", "offset" => 21})).to eq("search_history chat fix-it from 21")
  end
end
