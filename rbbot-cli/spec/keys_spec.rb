RSpec.describe RbbotCli::Keys do
  subject(:keys) { described_class.new }

  it "reads typing, controls and sequences, a character's bytes split across reads included" do
    expect(keys.feed("hé\r\x0f\x03\e[A\e[13;2u\e\r")).to eq([[:text, "h"], [:text, "é"], :enter, :ctrl_o, :ctrl_c, :up, :newline, :newline])
    expect(keys.feed("\xE6\x97".b)).to eq([])
    expect(keys.feed("\xA5".b)).to eq([[:text, "日"]])
  end

  it "takes a paste whole, newlines and all, even across reads" do
    expect(keys.feed("\e[200~one\r\ntw")).to eq([])
    expect(keys.feed("o\e[201~x")).to eq([[:paste, "one\ntwo"], [:text, "x"]])
  end

  it "waits to tell Esc from the start of a sequence" do
    expect(keys.feed("\e")).to eq([])
    expect(keys).to be_pending_escape
    expect(keys.flush).to eq([:esc])
    expect(keys.feed("\e")).to eq([])
    expect(keys.feed("[B")).to eq([:down])
  end
end
