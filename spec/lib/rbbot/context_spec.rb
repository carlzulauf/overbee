require "rails_helper"

RSpec.describe Rbbot::Context do
  let(:context) { described_class.new(host: hosts(:local), directory: Dir.home, model: "qwen3-coder:30b") }

  it "lints, runs as written and records a script" do
    script = context.run_ruby("puts 'hi'")
    expect(script).to be_persisted
    expect(script).to have_attributes(tool: "execute_ruby", status: "ran", source: "puts 'hi'", source_run: "puts 'hi'",
      stdout: "hi\n", exit_status: 0, model: "qwen3-coder:30b", host_name: "local", directory: Dir.home)
    expect(script.lint_result).not_to be_changed
    expect(script.lint_result.warnings.map(&:cop)).to eq(["Style/StringLiterals"])
  end

  it "runs a script with lint offenses, recording them" do
    script = context.run_ruby(%(eval("puts 1")))
    expect(script).to have_attributes(status: "ran", stdout: "1\n", exit_status: 0)
    expect(script.lint_result.offenses.map(&:cop)).to eq(["Style/EvalWithLocation"])
  end

  it "records a script with syntax errors, without running it" do
    script = context.run_ruby("def (")
    expect(script).to have_attributes(status: "rejected", stdout: nil, exit_status: nil)
    expect(script.lint_result.syntax_errors).to be_present
  end

  it "asks for approval with the script as it will run, and records a decline" do
    asked = nil
    context.approver = ->(kind, payload, _context) {
      asked = [kind, payload]
      Rbbot::Approval.reject("Not now")
    }
    script = context.run_ruby("puts 'hi'")
    expect(asked).to eq([:script, {source: "puts 'hi'", original: "puts 'hi'"}])
    expect(script).to have_attributes(status: "declined", note: "Not now", stdout: nil)
  end

  it "approves without asking while auto says so, checking it at each call" do
    auto = true
    asked = 0
    context = described_class.new(host: hosts(:local), directory: Dir.home, auto: -> { auto },
      approver: ->(*) {
        asked += 1
        Rbbot::Approval.reject("No")
      })
    expect(context.run_ruby("puts 1").status).to eq("ran")
    auto = false
    expect(context.run_ruby("puts 2").status).to eq("declined")
    auto = true
    expect(context.run_ruby("puts 3").status).to eq("ran")
    expect(asked).to eq(1)
  end

  it "records what record_stdout keeps of the output, with all of it on the script it returns" do
    script = context.run_ruby(%(puts "kept"\nputs "bul" + "ky"), tool: "probe", lint: false, approve: false, record_stdout: ->(stdout) { stdout.lines.first })
    expect(script.full_stdout).to eq("kept\nbulky\n")
    expect(script.reload.stdout).to eq("kept\n")
    expect(Script.search("bulky")).to be_empty
  end

  it "skips approval and linting for overbee's own scripts" do
    context.approver = ->(*) { raise "asked" }
    expect(context.run_ruby("puts 'x'", tool: "probe", lint: false, approve: false).stdout).to eq("x\n")
  end

  it "stops the running script, and refuses any more" do
    Thread.new {
      sleep 0.3
      context.stop
    }
    expect(context.run_ruby("sleep 30").status).to eq("stopped")
    expect(context.run_ruby("puts 1")).to have_attributes(status: "declined", note: "Stopped")
  end

  it "passes output on as it comes" do
    chunks = []
    context.on_output = ->(stream, text) { chunks << [stream, text] }
    context.run_ruby(%(puts "streamed"))
    expect(chunks).to eq([[:stdout, "streamed\n"]])
  end

  it "waits on a poll until it's decided" do
    checks = 0
    decision = Rbbot::Approval.poll(context, interval: 0.01) { ((checks += 1) == 3) ? Rbbot::Approval.approve : nil }
    expect(decision).to be_approved
    expect(checks).to eq(3)
  end

  it "rejects a poll once the context stops" do
    context.stop
    expect(Rbbot::Approval.poll(context) { nil }).not_to be_approved
  end
end
