require "rails_helper"

RSpec.describe HostPanelComponent, type: :component do
  it "opens the new session form for its host from its menu" do
    host = Host.find_by!(name: "remote")
    page = render_inline(described_class.new(host: host))

    button = page.at_css("[popover]##{ActionView::RecordIdentifier.dom_id(host, :controls)} button[popovertarget=new-session]")
    expect(button.text.strip).to eq("New session")
    expect(button["popovertargetaction"]).to eq("show")
    expect(button["data-controller"]).to eq("new-session-for")
    expect(button["data-new-session-for-host-value"]).to eq("remote")
    expect(button["data-action"]).to eq("new-session-for#pick")
  end
end
