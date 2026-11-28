RSpec.describe RbbotCli::Markdown do
  let(:out) { terminal(width: 40) }
  let(:markdown) { described_class.new(out, RbbotCli::Highlighter.new(out, truecolor: true)) }

  def blocks(text, width = 40) = markdown.blocks(text, width).map { |lines| lines.map { plain(it) } }

  it "gives each top-level block its lines, wrapped" do
    expect(blocks("# Title\n\nThere are **412** files under `app`, which is quite a few of them.\n\n- one\n- two\n  1. nested")).to eq([
      ["Title"],
      ["There are 412 files under app, which is", "quite a few of them."],
      ["• one", "• two", "  1. nested"]
    ])
  end

  it "highlights code, aligns tables, quotes, rules, and links with their URLs" do
    rendered = markdown.blocks("```ruby\nputs 1\n```\n\n| a | bb |\n|---|---|\n| 1 | 2 |\n\n> said\n\n---\n\n[docs](http://x.test)", 40)
    expect(rendered[0].first).to include("\e[38;2;")
    expect(rendered.map { |lines| lines.map { plain(it) } }.drop(1)).to eq([["a  bb", "1  2 "], ["│ said"], ["─" * 40], ["docs http://x.test"]])
    expect(rendered.last.first).to include("\e]8;;http://x.test\e\\")
  end

  it "links attachments to their pages, once it knows the project's" do
    text = "![chart](attachment:42) and [the log](attachment:43)"
    expect(blocks(text, 80)).to eq([["![chart](attachment:42) and the log attachment:43"]])
    expect(markdown.blocks(text, 80).first.first).to include("\e]8;;attachment:42\e\\")
    markdown.attachments = "http://overbee.test/hosts/frix/projects/app/uploads/"
    rendered = markdown.blocks(text, 80).first.first
    expect(rendered).to include("\e]8;;http://overbee.test/hosts/frix/projects/app/uploads/42\e\\", "\e]8;;http://overbee.test/hosts/frix/projects/app/uploads/43\e\\")
  end

  it "writes images and HTML as the model wrote them" do
    text = <<~MD
      A cat: ![a cat](https://x.test/cat.png "Cat") and <b>bold</b>

      <div align="center">
        <video src="https://x.test/a.mp4" controls></video>
      </div>

      - <span>listed</span>
    MD
    rendered = markdown.blocks(text, 80)
    expect(rendered.map { |lines| lines.map { plain(it) } }).to eq([
      [%(A cat: ![a cat](https://x.test/cat.png "Cat") and <b>bold</b>)],
      [%(<div align="center">), %(  <video src="https://x.test/a.mp4" controls></video>), "</div>"],
      ["• <span>listed</span>"]
    ])
    expect(rendered.first.first).to include("\e]8;;https://x.test/cat.png\e\\")
  end

  it "writes plain text when it's piped" do
    piped = terminal(tty: false)
    expect(described_class.new(piped, RbbotCli::Highlighter.new(piped)).blocks("**hi** [docs](http://x.test)", 40)).to eq([["hi docs (http://x.test)"]])
  end
end
