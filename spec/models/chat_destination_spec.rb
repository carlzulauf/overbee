require "rails_helper"

RSpec.describe ChatDestination do
  let(:remote) { hosts(:remote) }
  let(:local) { hosts(:local) }

  def scanned(*lines) = lines.map { "#{it}\n" }.join

  before { allow(described_class).to receive(:own_port) { 3335 } }

  it "finds each overbee running on a machine by its port" do
    output = scanned("checkout /home/carl/projects/overbee", "listen 0.0.0.0:22", "listen 127.0.0.1:3337", "listen [::]:3336")
    destinations = described_class.parse(remote, output)
    expect(destinations.map { [it.port, it.environment, it.running?] }).to eq([[3336, "production", true], [3337, "native", true]])
  end

  it "leaves out this overbee, on this machine" do
    output = scanned("listen 127.0.0.1:3335", "listen 127.0.0.1:3337")
    expect(described_class.parse(local, output).map(&:port)).to eq([3337])
    expect(described_class.parse(remote, output).map(&:port)).to eq([3335, 3337])
  end

  it "offers a checkout with nothing running, in the environment whose database was last written" do
    output = scanned("checkout /home/carl/projects/overbee",
      "database 1700000000 /home/carl/projects/overbee/storage/development.sqlite3",
      "database 1800000000 /home/carl/projects/overbee/storage/native.sqlite3")
    destination = described_class.parse(remote, output).sole
    expect(destination).to have_attributes(running?: false, environment: "native", checkout: "/home/carl/projects/overbee", key: "remote-off")
  end

  it "offers nothing without a checkout or a server, or for this overbee's own checkout" do
    expect(described_class.parse(remote, scanned("listen 0.0.0.0:22"))).to be_empty
    own = scanned("checkout /home/carl/projects/overbee", "database 1 /home/carl/projects/overbee/storage/development.sqlite3", "listen 127.0.0.1:3335")
    expect(described_class.parse(local, own)).to be_empty
  end

  it "adds the chat to a stopped one's database with rails runner, from what it prints" do
    destination = described_class.new(host: remote, port: nil, environment: "development", checkout: "/home/carl/projects/overbee")
    chat = local.projects.create!(key: "app", directory: "/src/app").chats.create!(title: "Hi")
    allow(remote).to receive(:home) { "/home/carl" }
    received = nil
    allow(destination).to receive(:capture) do |argv, input|
      received = [argv, JSON.parse(input)]
      ["direnv: loading\n#{ChatDestination::RESULT}{\"chat\":{\"id\":7,\"slug\":\"hi\"}}\n", instance_double(Process::Status, success?: true)]
    end

    expect(destination.send!(chat)).to eq("id" => 7, "slug" => "hi")
    argv, payload = received
    expect(argv.first(2)).to eq(["ssh", *Host::SSH_OPTIONS].first(2))
    remote = Shellwords.split(argv.last)
    expect(remote.first(2)).to eq(["sh", "-c"])
    expect(remote[2]).to include("bin/rails runner")
    expect(remote[4, 2]).to eq(["/home/carl/projects/overbee", "development"])
    expect(remote[6]).to include("ChatTransfer.import!")
    expect(payload.dig("transfer", "chat", "title")).to eq("Hi")
  end

  it "says why a runner failed" do
    destination = described_class.new(host: remote, port: nil, environment: "native", checkout: "/x")
    chat = local.projects.create!(key: "app", directory: "/src/app").chats.create!
    allow(remote).to receive(:home) { "/home/carl" }
    allow(destination).to receive(:capture) { ["boom\nActiveRecord::PendingMigrationError: migrate\n", instance_double(Process::Status, success?: false)] }
    expect { destination.send!(chat) }.to raise_error(ChatDestination::Error, /remote's native database: .*PendingMigrationError/)
  end
end
