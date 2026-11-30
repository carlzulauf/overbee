require "rails_helper"

RSpec.describe ChatSendDestinationComponent, type: :component do
  let(:chat) { hosts(:local).projects.create!(key: "app", directory: "/src/app").chats.create! }
  let(:destination) { ChatDestination.new(host: hosts(:remote), port: 3336, environment: "production", checkout: nil) }

  def row(**options)
    render_inline(described_class.new(chat:, key: "remote-3336", **options)).at_css("li")
  end

  it "is a destination with its Send, as its own row to replace" do
    found = row(destination:)
    expect(found["id"]).to eq(described_class.target("remote-3336"))
    expect(found.text).to include("remote", "production · running on 3336")
    expect(found.at_css("form button").text).to eq("Send")
  end

  it "is named by its label, while it's sending and there's no destination" do
    sending = row(label: "remote (production)", state: :sending)
    expect(sending.text).to include("remote (production)", "Sending…")
    expect(sending.at_css("form")).to be_nil
  end

  it "says where it was sent, linked unless that's the other overbee's own localhost" do
    sent = row(destination:, state: :sent, sent: {"slug" => "count", "url" => "https://overbee.mrks.io/x"})
    expect(sent.text).to include("Sent as count")
    expect(sent.at_css("a")["href"]).to eq("https://overbee.mrks.io/x")
    expect(sent.at_css("form")).to be_nil

    expect(row(destination:, state: :sent, sent: {"id" => 3, "url" => "http://localhost:3000/x"}).at_css("a")).to be_nil
  end

  it "says why it failed, and has it tried again" do
    failed = row(destination:, state: "failed", message: "Refused")
    expect(failed.text).to include("Refused")
    expect(failed.at_css("form button").text).to eq("Retry")
  end

  it "turns away a state it doesn't know" do
    expect { described_class.new(chat:, key: "x", state: :lost) }.to raise_error(ArgumentError, /lost/)
  end
end
