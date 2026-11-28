require "rails_helper"
require "tmpdir"

# A chat's scripts, run in its resident Ruby process on this machine, and
# the records of those processes
RSpec.describe RubyProcess do
  let(:directory) { Dir.mktmpdir("rbbot") }
  let(:project) { hosts(:local).projects.create!(key: "scratch", directory: directory) }
  let(:server) { ModelServer.new(name: "frix", base_url: "http://frix:11434/v1", kind: "ollama").tap { |server| server.save!(validate: false) } }
  let(:model) { server.llm_models.create!(model_id: "qwen3:30b", enabled: true, context_length: 32768) }
  let(:chat) { project.chats.create!(llm_model: model, title: "Counting") }
  let(:context) { Rbbot::Context.new(host: hosts(:local), directory:, chat:, model: "qwen3:30b") }
  let(:tool) { Rbbot::Tools::ExecuteRuby.new }

  after { FileUtils.rm_rf(directory) }

  it "runs a chat's scripts in its process, telling the model what's kept, and recording the process" do
    first = tool.report(context.run_ruby(%(numbers = [1, 2, 3]\ndef total(list) = list.sum\nnumbers)))
    expect(first).to include("This script started the chat's Ruby process", "=> [1, 2, 3]",
      "Defined: locals `numbers`; methods `total`.")
    second = context.run_ruby("total(numbers)")
    expect(tool.report(second)).to include("=> 6")
    expect(tool.report(second)).not_to include("started")
    expect(second).to have_attributes(value: "6", status: "ran", ruby_process: RubyProcess.sole)
    expect(RubyProcess.sole).to have_attributes(chat:, project:, name: "chat-#{chat.id}", status: "running", scripts_count: 2,
      pid: be > 0, memory: be > 0)
  end

  it "tells the model when a new process has lost what the last one kept" do
    context.run_ruby("kept = 1")
    Rbbot::Resident.shutdown(hosts(:local), "chat-#{chat.id}")
    result = tool.report(context.run_ruby("defined?(kept).inspect"))
    expect(result).to include("This script started a new Ruby process for the chat. The one before, started",
      "which ran 1 script, is gone", "=> \"nil\"")
    expect(RubyProcess.order(:id).pluck(:status)).to eq(%w[gone running])
  end

  it "runs a chat's other tools, and a context with no chat, each in a ruby of its own" do
    context.run_ruby("@here = 1")
    expect(context.run_ruby("puts defined?(@here).inspect", tool: "probe", lint: false, approve: false).stdout).to eq("nil\n")
    no_chat = Rbbot::Context.new(host: hosts(:local), directory:)
    expect(no_chat.run_ruby("puts defined?(@here).inspect").stdout).to eq("nil\n")
  end

  it "checks on running processes, marking those that are gone" do
    context.run_ruby("1")
    gone = RubyProcess.create!(host: hosts(:local), name: "chat-424242", started_at: 1.hour.ago, pid: 1)
    RubyProcess.check_all!
    expect(gone.reload.status).to eq("gone")
    expect(RubyProcess.find_by(chat:)).to have_attributes(status: "running", memory: be > 0)
  end

  it "stops every process at boot" do
    context.run_ruby("1")
    RubyProcess.stop_all!
    expect(RubyProcess.pluck(:status)).to eq(["gone"])
    expect(Rbbot::Resident.processes(hosts(:local))).to eq([])
  end
end
