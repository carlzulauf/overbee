require "rails_helper"

RSpec.describe DeployStatus do
  let(:running) { "a6925952660758b42b016b5faa1b0b77dd49d0c7" }
  let(:latest) { "f00dfacec0ffee00000000000000000000000001" }

  before { described_class.counts.clear }

  def status(**options) = described_class.new(deployed: running, **options)

  it "is up to date until GitHub says main's moved, or when it's moved to what's running" do
    expect(status).to be_up_to_date
    expect(status.latest).to eq(running)
    expect(status(latest: running).behind).to eq(0)
  end

  it "counts how far behind main's latest what's running is, with git, once" do
    allow(described_class).to receive(:git).with("rev-list", "--count", "#{running}..#{latest}").once.and_return("3")

    expect(status(latest:).behind).to eq(3)
    expect(status(latest:)).not_to be_up_to_date
    expect(status(latest:).behind).to eq(3)
  end

  it "is up to date when what's running is ahead of what GitHub last said" do
    allow(described_class).to receive(:git).and_return("0")
    expect(status(latest:)).to be_up_to_date
  end

  it "can't say how far behind it is until main's fetched, and asks again then" do
    allow(described_class).to receive(:git).and_return(nil, "2")

    expect(status(latest:).behind).to be_nil
    expect(status(latest:)).not_to be_up_to_date
    expect(status(latest:).behind).to eq(2)
  end

  it "is deploying for a while after a deploy's started, until what it deployed is running" do
    allow(described_class).to receive(:git).and_return("1")
    started = {"sha" => latest, "at" => Time.current.iso8601}

    expect(status(latest:, deploying: started)).to be_deploying
    expect(status(latest:, deploying: started.merge("at" => 20.minutes.ago.iso8601))).not_to be_deploying
    expect(described_class.new(deployed: latest, latest:, deploying: started)).not_to be_deploying
    expect(status(latest:)).not_to be_deploying
  end

  it "reads what GitHub said, and what deploy was started, from the settings" do
    allow(described_class).to receive(:running_revision).and_return(running)
    described_class.main_moved!(latest)
    described_class.deploying!(latest)

    current = described_class.current
    expect(current.deployed).to eq(running)
    expect(current.latest).to eq(latest)
    expect(current.instance_variable_get(:@deploying)["sha"]).to eq(latest)
  end

  it "knows the commit overbee's checkout is on" do
    expect(described_class.running_revision).to match(/\A\h{40}\z/)
  end

  it "links a commit on GitHub, by its short sha" do
    expect(status.short(latest)).to eq("f00dfac")
    expect(status.commit_url(latest)).to eq("https://github.com/carlzulauf/overbee/commit/#{latest}")
  end

  it "shows the status on every page following its stream" do
    allow(described_class).to receive(:running_revision).and_return(running)
    described_class.broadcast

    sent = ActionCable.server.pubsub.broadcasts("deploy_status").map { JSON.parse(it) }
    expect(sent.join).to include(%(action="replace" target="deploy-status"), %(action="replace" target="account-deploy-status"))
  end
end
