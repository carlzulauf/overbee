require "rails_helper"

RSpec.describe TurboComponents do
  let(:component) { FlashComponent.new(alert: nil, notice: "Saved") }

  def broadcast_of(stream)
    ActionCable.server.pubsub.broadcasts(stream).last.then { JSON.parse(it) }
  end

  it "broadcasts a component from anywhere as the component alone, not in the page's layout" do
    Turbo::StreamsChannel.broadcast_replace_to "components", target: "toast", renderable: component

    sent = broadcast_of("components")
    expect(sent).to include(%(<turbo-stream action="replace" target="toast">), "Saved")
    expect(sent).not_to include("<html", "<body")
  end

  it "broadcasts a component from a model as the component alone too" do
    host = hosts(:local)
    host.broadcast_append_to host, target: "toasts", renderable: component

    sent = broadcast_of(host.to_gid_param)
    expect(sent).to include(%(action="append" target="toasts"), "Saved")
    expect(sent).not_to include("<html")
  end

  it "says a component can't be broadcast later, where it's asked to be" do
    expect { Turbo::StreamsChannel.broadcast_replace_later_to "components", target: "toast", renderable: component }
      .to raise_error(ArgumentError, /broadcast_replace_to/)
  end
end
