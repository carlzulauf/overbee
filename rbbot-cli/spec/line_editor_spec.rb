RSpec.describe RbbotCli::LineEditor do
  subject(:editor) { described_class.new }

  it "edits where the cursor is, by words and lines" do
    editor.insert("hello world")
    editor.word_left
    editor.insert("big ")
    expect(editor.text).to eq("hello big world")
    editor.kill_word
    expect(editor.text).to eq("hello world")
    editor.end_of_line
    editor.backspace
    editor.insert("d!\nnext")
    editor.kill_line
    expect(editor.text).to eq("hello world!\n")
  end

  it "takes text back to edit, as if typed, the cursor at its end" do
    editor.history = ["first"]
    editor.up
    editor.edit("queued one")
    expect(editor.render(20)).to eq([["queued one"], [0, 10]])
    editor.insert("!")
    expect(editor.text).to eq("queued one!")
  end

  it "wraps in the box, and says where the cursor is" do
    editor.insert("abcdefgh\nxy")
    expect(editor.render(5)).to eq([%w[abcde fgh xy], [2, 2]])
    editor.up
    expect(editor.render(5).last).to eq([0, 2])
  end

  it "goes up through my earlier messages from the first line, and back down to what was typed" do
    editor.history = ["first", "second"]
    editor.insert("draft")
    editor.up
    expect(editor.text).to eq("second")
    editor.up
    expect(editor.text).to eq("first")
    editor.down
    editor.down
    expect(editor.text).to eq("draft")
  end
end
