require "rails_helper"

RSpec.describe Rbbot::HostCall do
  let(:runner) { Rbbot::Runner.new(hosts(:local), Dir.home) }

  def run(call) = runner.run(call.source)

  it "gives the script its data, and takes its result from between this run's markers" do
    call = described_class.new(<<~RUBY, name: "rbbot")
      puts "### a dev shell's banner ###"
      rbbot_result(hello: RBBOT_DATA.fetch("name"))
      puts "and something after"
    RUBY
    result = run(call)
    expect(result.stdout).to start_with("### a dev shell's banner ###\n")
    expect(call.result(result.stdout)).to eq("hello" => "rbbot")
  end

  it "takes a result that spans lines, and text as it is" do
    call = described_class.new(%(rbbot_output(JSON.pretty_generate(a: [1, 2], b: "x\\ny"))))
    stdout = "banner\n#{run(call).stdout}more\n"
    expect(call.output(stdout)).to eq(JSON.pretty_generate(a: [1, 2], b: "x\ny"))
    expect(call.output(stdout).lines.size).to be > 1
    expect(call.result(stdout)).to eq("a" => [1, 2], "b" => "x\ny")
  end

  it "keeps text that looks like a marker, as each run's token is its own" do
    other = described_class.new("")
    call = described_class.new(%(rbbot_output(RBBOT_DATA.fetch("text"))), text: "\n#{other.token} end\n")
    expect(call.token).not_to eq(other.token)
    expect(call.output(run(call).stdout)).to eq("\n#{other.token} end\n")
  end

  it "says what was printed when there's no result" do
    call = described_class.new(%(puts "### banner ###"))
    stdout = run(call).stdout
    expect(call.output(stdout)).to be_nil
    expect { call.result(stdout) }.to raise_error(described_class::Error, "the host's script printed no result, only: ### banner ###")
  end

  it "says when the result isn't JSON" do
    call = described_class.new(%(rbbot_output("not json")))
    expect { call.result(run(call).stdout) }.to raise_error(described_class::Error, /printed a result that isn't JSON/)
  end
end
