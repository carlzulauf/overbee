require "rails_helper"

RSpec.describe SheetComponent, type: :component do
  it "renders a bottom modal holding its content, then its actions" do
    page = render_inline(described_class.new(tall: true, data: { terminal_target: "copyDialog" })) do |sheet|
      sheet.with_actions { "<button>Done</button>".html_safe }
      "<pre>text</pre>".html_safe
    end

    dialog = page.at_css("dialog.modal.modal-bottom")
    expect(dialog["data-terminal-target"]).to eq("copyDialog")
    expect(dialog.at_css(".modal-box")["class"]).to include("h-[85dvh]")
    expect(dialog.css(".modal-box > *").map(&:name)).to eq(%w(pre div))
    expect(dialog.at_css(".modal-action button").text).to eq("Done")
  end

  it "leaves out the actions row without actions" do
    page = render_inline(described_class.new) { "body" }
    expect(page.css(".modal-action")).to be_empty
    expect(page.at_css(".modal-box")["class"]).not_to include("h-[85dvh]")
  end
end
