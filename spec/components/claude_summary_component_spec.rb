require "rails_helper"

RSpec.describe ClaudeSummaryComponent, type: :component do
  def window(claude, name = "claude")
    Tmux::WindowInfo.new("work", 1, false, claude, name)
  end

  it "marks each window with Claude in it by what it's doing" do
    page = render_inline(described_class.new(windows: [window("busy"), window("", "shell"), window("waiting"), window("idle")]))

    expect(page.css("span").map { |span| [span.text, span["class"]] }).to eq([
      ["● claude", "badge badge-sm badge-soft badge-info"],
      ["? claude", "badge badge-sm badge-soft badge-error"],
      ["✓ claude", "badge badge-sm badge-soft badge-ghost"],
    ])
  end

  it "renders nothing without Claude" do
    expect(render_inline(described_class.new(windows: nil)).to_html).to be_empty
    expect(render_inline(described_class.new(windows: [window("")])).to_html).to be_empty
  end
end
