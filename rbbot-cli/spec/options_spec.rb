RSpec.describe RbbotCli::Options do
  it "starts a session with no options" do
    expect(described_class.new([]).command).to eq(:session)
  end

  it "takes the commands and their options" do
    options = described_class.new(%w[--list --all --host nax:3336 --machine dwarfstar])
    expect([options.command, options.all, options.host, options.machine]).to eq([:list, true, "nax:3336", "dwarfstar"])
    expect(described_class.new(%w[--resume lint-it --model qwen3.6-35b --auto]).then { [it.resume, it.model, it.auto] }).to eq(["lint-it", "qwen3.6-35b", true])
    expect(described_class.new(%w[--system-prompt --json]).then { [it.command, it.json] }).to eq([:system_prompt, true])
  end

  it "says what's wrong with what it's given" do
    expect { described_class.new(%w[--nope]) }.to raise_error(RbbotCli::Error, "invalid option: --nope. See rbbot --help.")
    expect { described_class.new(%w[hello]) }.to raise_error(RbbotCli::Error, /takes no arguments but options: hello/)
  end
end
