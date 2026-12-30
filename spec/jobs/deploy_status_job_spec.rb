require "rails_helper"

RSpec.describe DeployStatusJob do
  it "fetches main, then shows the status everywhere" do
    expect(DeployStatus).to receive(:git).with("fetch", "--quiet", "origin", "main").ordered.and_return("")
    expect(DeployStatus).to receive(:broadcast).ordered
    described_class.perform_now
  end

  it "shows it all the same when the fetch fails" do
    allow(DeployStatus).to receive(:git).and_return(nil)
    expect(DeployStatus).to receive(:broadcast)
    described_class.perform_now
  end
end
