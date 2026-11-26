require "rails_helper"

RSpec.describe RbbotRuby do
  let(:package) { "/nix/store/abc-rbbot-ruby" }
  let(:remote) { Host.new(name: "remote", ssh: "carl@remote") }

  before { stub_const("ENV", ENV.to_h.merge("OVERBEE_RBBOT_RUBY" => package)) }

  it "is the package, which this machine has" do
    expect(described_class.on(Host.new(name: "local"))).to eq(package)
  end

  it "is nothing without a package" do
    stub_const("ENV", ENV.to_h.except("OVERBEE_RBBOT_RUBY"))
    expect(described_class.on(remote)).to be_nil
  end

  it "copies the package to an SSH host that hasn't it, once" do
    allow(remote).to receive(:run).and_return(Host::Result.new("missing\n", true), Host::Result.new("ok\n", true))
    expect(remote).to receive(:copy_store_path).with(package, what: "rbbot-ruby", timeout: described_class::COPY_TIMEOUT).once.and_return(nil)
    expect(described_class.on(remote)).to eq(package)
    expect(described_class.on(remote)).to eq(package)
    expect(remote).to have_received(:run).twice
  end

  it "uses the package an SSH host has, rooting it there" do
    allow(remote).to receive(:run).and_return(Host::Result.new("ok\n", true))
    expect(remote).not_to receive(:copy_store_path)
    expect(described_class.on(remote)).to eq(package)
    expect(remote).to have_received(:run).with("sh", "-c", described_class::PLACE, "rbbot-ruby", package, timeout: 30)
  end

  it "gives up on a host for a while when the copy fails" do
    allow(remote).to receive(:run).and_return(Host::Result.new("missing\n", true))
    allow(remote).to receive(:copy_store_path).and_return("couldn't copy rbbot-ruby to remote: no route")
    expect(described_class.on(remote)).to be_nil
    expect(described_class.on(remote)).to be_nil
    expect(remote).to have_received(:copy_store_path).once

    travel(described_class::RETRY + 1.second) { described_class.on(remote) }
    expect(remote).to have_received(:copy_store_path).twice
  end

  it "answers at once while it's being copied, when it's not to wait" do
    copying = Queue.new
    allow(remote).to receive(:run).and_return(Host::Result.new("missing\n", true), Host::Result.new("ok\n", true))
    allow(remote).to receive(:copy_store_path) { copying.pop }
    expect(described_class.on(remote, wait: false)).to be_nil
    copying << nil
    expect(described_class.on(remote)).to eq(package)
  end
end
