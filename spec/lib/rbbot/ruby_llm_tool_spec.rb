require "rails_helper"
require "ruby_llm/test_helper"

# A RubyLLM chat with scripted replies, through the real conversation loop
RSpec.describe Rbbot::RubyLlmTool do
  include RubyLLM::TestHelper

  let(:directory) { Dir.mktmpdir("rbbot") }
  let(:context) { Rbbot::Context.new(host: hosts(:local), directory:, approver: ->(*) { raise "the chat asks instead" }) }
  let(:chat) do
    RubyLLM.chat(model: "rbbot-test", provider: :openai, assume_model_exists: true).with_tools(*described_class.for(context))
  end

  before { allow(context).to receive(:skills).and_return(Rbbot::SkillCatalog.new({}, built_in: Pathname(directory).join("none"))) }
  after { FileUtils.rm_rf(directory) }

  it "offers the tools under their own names and schemas" do
    stub_replies "Hi"
    tool = chat.tools[:execute_ruby]
    expect(tool.description).to include("argv array")
    expect(tool.parameters_schema["required"]).to eq(["code"])
    expect(chat.tools.keys).to eq(%i[edit_file execute_ruby read_file search_scripts])
  end

  it "pauses for approval, and runs the script once it's given" do
    stub_replies tool_call(:execute_ruby, code: "puts 'approved'"), "Done."
    chat.ask("Say approved")
    expect(chat).to be_waiting
    question = chat.pending_questions.first
    expect(question.message).to include(%(```ruby\nputs "approved"\n```))
    expect(Script.count).to eq(0)

    chat.answer(question, decision: "run")
    expect(chat.complete.content).to eq("Done.")
    expect(Script.last).to have_attributes(status: "ran", stdout: "approved\n")
    expect(chat.messages.find { |message| message.role == :tool }.content).to include("approved")
  end

  it "tells the model why a script was rejected" do
    stub_replies tool_call(:execute_ruby, code: "puts 1"), "OK."
    chat.ask("Print 1")
    chat.answer(chat.pending_questions.first, decision: "reject", reason: "Use 2")
    chat.complete
    expect(chat.messages.find { |message| message.role == :tool }.content).to eq("The script wasn't run: Use 2.")
    expect(Script.last).to have_attributes(status: "declined", note: "Use 2")
  end

  it "doesn't ask on auto-run" do
    context.approver = Rbbot::Approval::AUTO
    stub_replies tool_call(:execute_ruby, code: "puts 'auto'"), "Done."
    chat.ask("Go")
    expect(chat).not_to be_waiting
    expect(Script.last.stdout).to eq("auto\n")
  end
end
