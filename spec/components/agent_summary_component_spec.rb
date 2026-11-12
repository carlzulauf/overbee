require "rails_helper"

RSpec.describe AgentSummaryComponent, type: :component do
  def window(agent, name = "claude")
    Tmux::WindowInfo.new("work", 1, false, agent, name)
  end

  it "marks each window with Claude or pi in it by what it's doing" do
    windows = [window("busy"), window(nil, "shell"), window("waiting", "pi"), window("idle")]
    page = render_inline(described_class.new(windows:))

    expect(page.css("span").map { |span| [span.text, span["class"]] }).to eq([
      ["● claude", "badge badge-sm badge-soft badge-info"],
      ["? pi", "badge badge-sm badge-soft badge-error"],
      ["✓ claude", "badge badge-sm badge-soft badge-ghost"],
    ])
  end

  it "renders nothing without an agent" do
    expect(render_inline(described_class.new(windows: nil)).to_html).to be_empty
    expect(render_inline(described_class.new(windows: [window(nil)])).to_html).to be_empty
  end
end
