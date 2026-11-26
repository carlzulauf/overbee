RSpec.describe RbbotCli::Client do
  # What the overbee answers, and what was asked of it
  def client_for(info)
    login = instance_double(RbbotCli::Login, interactive?: false)
    client = described_class.new("http://overbee.test", credentials: RbbotCli::Credentials.new, login: login)
    sent = []
    allow(client).to receive(:send_request) do |_method, path, _body, token:|
      sent << [path, token]
      path == "/api" ? info : { "ok" => true }
    end
    [client, login, sent]
  end

  it "asks an overbee with no sign in without a token, and never signs in" do
    client, login, sent = client_for("api" => RbbotCli::API, "min_cli" => "0.0.1", "sign_in" => false)
    expect(login).not_to receive(:sign_in!)
    expect(client.get("/api/models")).to eq("ok" => true)
    expect(sent).to eq([["/api", nil], ["/api/models", nil]])
    expect(client.token_to_send).to be_nil
  end

  it "signs in first to any other, then sends its token" do
    client, login, sent = client_for("api" => RbbotCli::API, "min_cli" => "0.0.1")
    expect(login).to receive(:sign_in!) { client.credentials.save("http://overbee.test", "rbbot_t", machine: "frix") }
    client.get("/api/models")
    expect(sent.last).to eq(["/api/models", "rbbot_t"])
    expect(client).not_to be_open
  end
end
