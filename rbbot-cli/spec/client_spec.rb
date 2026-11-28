require "socket"

RSpec.describe RbbotCli::Client do
  # What the overbee answers, and what was asked of it
  def client_for(info)
    login = instance_double(RbbotCli::Login, interactive?: false)
    client = described_class.new("http://overbee.test", credentials: RbbotCli::Credentials.new, login: login)
    sent = []
    allow(client).to receive(:send_request) do |_method, path, _body, token:, form: nil|
      sent << [path, token]
      (path == "/api") ? info : {"ok" => true}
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
  it "uploads a file as multipart form data, with fields beside it" do
    server = TCPServer.new("127.0.0.1", 0)
    received = +""
    thread = Thread.new do
      socket = server.accept
      received << socket.readpartial(65_536) until received.match?(/--\r\n(\r\n0\r\n\r\n)?\z/)
      body = %({"attachment":{"id":44}})
      socket.write("HTTP/1.1 201 Created\r\nContent-Type: application/json\r\nContent-Length: #{body.bytesize}\r\nConnection: close\r\n\r\n#{body}")
      socket.close
    end
    client = described_class.new("http://127.0.0.1:#{server.addr[1]}", credentials: RbbotCli::Credentials.new, login: instance_double(RbbotCli::Login))
    allow(client).to receive(:check_version!)
    allow(client).to receive(:open?).and_return(true)
    Dir.mktmpdir do |dir|
      File.binwrite(File.join(dir, "shot.png"), "PNG bytes")
      expect(client.upload("/api/project/attachments", File.join(dir, "shot.png"), {directory: "/src/app", machine: nil})).to eq("attachment" => {"id" => 44})
    end
    thread.join(5)
    expect(received).to start_with("POST /api/project/attachments HTTP/1.1\r\n")
    expect(received).to include("multipart/form-data; boundary=", %(name="directory"\r\n\r\n/src/app\r\n), %(name="file"; filename="shot.png"), "PNG bytes")
    expect(received).not_to include(%(name="machine"))
  ensure
    server&.close
  end
end
