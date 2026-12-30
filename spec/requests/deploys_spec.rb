require "rails_helper"
require "support/sign_in_helpers"

RSpec.describe "POST /deploy, the Deploy button", type: :request do
  let(:running) { "a6925952660758b42b016b5faa1b0b77dd49d0c7" }
  let(:latest) { "f00dfacec0ffee00000000000000000000000001" }
  let(:started) { [] }

  before do
    stub_const("OVERBEE", OVERBEE.merge(github_deploys: true))
    DeployStatus.counts.clear
    allow(DeployStatus).to receive_messages(running_revision: running, git: "2")
    allow(Open3).to receive(:capture2e) do |*command|
      started << command
      ["", instance_double(Process::Status, success?: true)]
    end
    DeployStatus.main_moved!(latest)
    sign_in
  end

  it "shows the status at the top of settings, and in the account menu" do
    get "/settings"
    page = Nokogiri::HTML(response.body)
    expect(page.at_css("section").at_css("#deploy-status h2").text).to eq("Overbee is 2 commits behind main")
    expect(page.at_css("#account-deploy-status").text).to include("2 commits behind")
  end

  it "deploys main's latest in a unit of its own, by bin/deploy_latest, and says it's deploying" do
    post "/deploy", headers: {"Referer" => "http://overbee.test/settings"}

    expect(response).to redirect_to("/settings")
    expect(flash[:notice]).to eq("Deploying f00dfac. overbee restarts once it's built.")
    command = started.sole
    expect(command.first(3)).to eq(["systemd-run", "--user", "--unit"])
    expect(command).to include(match(/\Aoverbee-deploy-\d{8}-\d{6}-f00dfac\z/), "--collect", "--working-directory=#{Rails.root}")
    expect(command.last).to eq("bin/deploy_latest")
    expect(DeployStatus.current).to be_deploying
  end

  it "says so when the deploy couldn't start" do
    allow(Open3).to receive(:capture2e).and_return(["Unit overbee-deploy-x already exists.", instance_double(Process::Status, success?: false)])
    post "/deploy"
    expect(flash[:alert]).to include("already exists")
    expect(DeployStatus.current).not_to be_deploying
  end

  it "doesn't deploy an overbee that doesn't deploy itself" do
    stub_const("OVERBEE", OVERBEE.merge(github_deploys: false))
    post "/deploy"
    expect(flash[:alert]).to eq("This overbee doesn't deploy itself.")
    expect(started).to be_empty
  end
end
