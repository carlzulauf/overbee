require "rails_helper"

RSpec.describe "POST /webhooks/github, GitHub's webhook", type: :request do
  let(:secret) { "webhook-secret" }
  let(:sha) { "a6925952660758b42b016b5faa1b0b77dd49d0c7" }
  let(:started) { [] }

  before do
    stub_const("OVERBEE", OVERBEE.merge(github_deploys: true))
    allow(GithubDeploy).to receive(:secret).and_return(secret)
    allow(Open3).to receive(:capture2e) do |*command|
      started << command
      ["", instance_double(Process::Status, success?: true)]
    end
  end

  def json = JSON.parse(response.body)

  def deliver(event, payload, signed_with: secret)
    body = payload.to_json
    signature = "sha256=#{OpenSSL::HMAC.hexdigest("SHA256", signed_with, body)}"
    post "/webhooks/github", params: body, headers: {
      "Content-Type" => "application/json", "X-GitHub-Event" => event,
      "X-GitHub-Delivery" => "72d3162e", "X-Hub-Signature-256" => signature
    }
  end

  it "deploys a push to main, in a unit of its own, by bin/deploy_latest" do
    deliver("push", {ref: "refs/heads/main", after: sha, deleted: false})
    expect(response).to have_http_status(:accepted)
    expect(json["deploying"]).to match(/\Aoverbee-deploy-\d{8}-\d{6}-a692595\z/)
    command = started.sole
    expect(command.first(3)).to eq(["systemd-run", "--user", "--unit"])
    expect(command).to include(json["deploying"], "--collect", "--working-directory=#{Rails.root}")
    expect(command.last).to eq("bin/deploy_latest")
  end

  it "lets other branches be, and main deleted, and other events, and answers a ping" do
    deliver("push", {ref: "refs/heads/pr-assets", after: sha, deleted: false})
    expect(response).to have_http_status(:no_content)
    deliver("push", {ref: "refs/heads/main", after: "0" * 40, deleted: true})
    expect(response).to have_http_status(:no_content)
    deliver("pull_request", {action: "closed"})
    expect(response).to have_http_status(:no_content)
    deliver("ping", {zen: "Keep it logically awesome."})
    expect(response).to have_http_status(:ok)
    expect(json["message"]).to eq("pong")
    expect(started).to be_empty
  end

  it "turns away a delivery that isn't signed with the secret, or isn't signed" do
    deliver("push", {ref: "refs/heads/main", after: sha}, signed_with: "guessed")
    expect(response).to have_http_status(:unauthorized)
    post "/webhooks/github", params: {ref: "refs/heads/main"}.to_json,
      headers: {"Content-Type" => "application/json", "X-GitHub-Event" => "push"}
    expect(response).to have_http_status(:unauthorized)
    expect(started).to be_empty
  end

  it "says so when the deploy couldn't start" do
    allow(Open3).to receive(:capture2e).and_return(["Unit overbee-deploy-x already exists.", instance_double(Process::Status, success?: false)])
    deliver("push", {ref: "refs/heads/main", after: sha, deleted: false})
    expect(response).to have_http_status(:internal_server_error)
    expect(json["error"]).to include("already exists")
  end

  it "isn't there where deploys aren't on, or there's no secret" do
    stub_const("OVERBEE", OVERBEE.merge(github_deploys: false))
    deliver("push", {ref: "refs/heads/main", after: sha})
    expect(response).to have_http_status(:not_found)

    stub_const("OVERBEE", OVERBEE.merge(github_deploys: true))
    allow(GithubDeploy).to receive(:secret).and_return(nil)
    deliver("ping", {}, signed_with: "")
    expect(response).to have_http_status(:not_found)
    expect(started).to be_empty
  end
end
