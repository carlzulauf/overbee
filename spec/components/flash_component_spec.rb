require "rails_helper"

RSpec.describe FlashComponent, type: :component do
  it "shows an alert as an error" do
    alert = render_inline(described_class.new(alert: "Nope", notice: nil)).at_css("[role=alert]")
    expect(alert.at_css("span").text).to eq("Nope")
    expect(alert["class"].split).to include("alert", "alert-error")
  end

  it "shows a notice as info" do
    notice = render_inline(described_class.new(alert: nil, notice: "Signed out")).at_css("[role=status]")
    expect(notice.at_css("span").text).to eq("Signed out")
    expect(notice["class"].split).to include("alert", "alert-info")
  end

  it "renders nothing without either" do
    expect(render_inline(described_class.new(alert: nil, notice: nil)).to_html).to be_empty
  end
end
