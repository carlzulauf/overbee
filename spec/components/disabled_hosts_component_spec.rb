require "rails_helper"

RSpec.describe DisabledHostsComponent, type: :component do
  it "lists disabled machines collapsed, each with enable and delete buttons" do
    page = render_inline(described_class.new(hosts: [hosts(:local), hosts(:remote)]))

    expect(page.at_css("details:not([open]) summary").text).to eq("Disabled machines (2)")
    expect(page.css("li.list-row").map { |row| row.at_css("div").text.squish }).to eq(["local this machine", "remote carl@remote"])
    forms = page.css("li.list-row form")
    expect(forms.map { |form| form["action"] }.uniq).to eq(%w(/hosts/local /hosts/remote))
    expect(forms.map { |form| form.at_css("input[name=_method]")["value"] }).to eq(%w(patch delete patch delete))
    expect(forms.first.at_css("input[name=enabled]")["value"]).to eq("true")
  end

  it "renders nothing without disabled machines" do
    expect(render_inline(described_class.new(hosts: [])).to_html).to be_empty
  end
end
