require "rails_helper"

RSpec.describe SheetComponent, type: :component do
  it "renders a modal holding its content, then its actions, closed by a click outside it" do
    page = render_inline(described_class.new(data: { terminal_target: "copyDialog" })) do |sheet|
      sheet.with_actions { "<button>Done</button>".html_safe }
      "<pre>text</pre>".html_safe
    end

    dialog = page.at_css("dialog.modal.modal-bottom")
    expect(dialog["data-terminal-target"]).to eq("copyDialog")
    expect(dialog.css(".modal-box > *").map(&:name)).to eq(%w(pre div))
    expect(dialog.at_css(".modal-action button").text).to eq("Done")
    expect(dialog.at_css("form.modal-backdrop")["method"]).to eq("dialog")
  end

  it "leaves out the actions row without actions" do
    page = render_inline(described_class.new) { "body" }
    expect(page.css(".modal-action")).to be_empty
  end
end
