RSpec.describe RbbotCli::Ansi do
  it "wraps words to a width by what shows, carrying a style on to the next line and closing it" do
    lines = described_class.word_wrap("plain \e[1mbold words that wrap\e[0m after", 12)
    expect(lines.map { plain(it) }).to eq(["plain bold", "words that", "wrap after"])
    expect(lines[0]).to end_with("\e[0m")
    expect(lines[1]).to start_with("\e[1m").and end_with("\e[0m")
    expect(lines.map { RbbotCli::Terminal.width_of(it) }).to all(be <= 12)
  end

  it "keeps newlines, cuts a word too long, and counts wide characters as two" do
    expect(described_class.word_wrap("a\nbb", 5)).to eq(["a", "bb"])
    expect(described_class.word_wrap("abcdefghij", 4)).to eq(%w[abcd efgh ij])
    expect(described_class.hard_wrap("日本語です", 4)).to eq(%w[日本 語で す])
  end

  it "reopens a link cut across lines" do
    link = "\e]8;;http://x\e\\a b c\e]8;;\e\\"
    lines = described_class.word_wrap(link, 3)
    expect(lines.size).to eq(2)
    expect(lines.last).to start_with("\e]8;;http://x\e\\")
  end
end
