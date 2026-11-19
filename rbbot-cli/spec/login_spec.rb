RSpec.describe RbbotCli::Login do
  # The overbee a login talks to, answering as CliLoginsController does
  let(:server) do
    Class.new do
      attr_reader :origin, :credentials, :polls

      def initialize(answers)
        @origin = "http://overbee.test"
        @credentials = RbbotCli::Credentials.new
        @answers = answers
        @polls = 0
      end

      def check_version! = nil

      def anonymous(_method, path, _body)
        return { "code" => "BCDF-GHJK", "secret" => "s", "url" => "http://overbee.test/cli/logins/BCDF-GHJK", "interval" => 2, "expires_in" => 600 } if path == "/cli/logins"
        @polls += 1
        answer = @answers.shift
        raise RbbotCli::Client::HttpError.new("The sign-in expired, or was used already.", 410) if answer == :gone
        answer
      end
    end
  end

  it "shows the code and the page, polls until it's approved, and keeps the token" do
    client = server.new([{ "status" => "pending" }, { "token" => "rbbot_t" }])
    err = StringIO.new
    login = described_class.new(client, err: err, sleeper: ->(_) {}, machine: "frix")
    allow(login).to receive(:interactive?).and_return(true)
    expect(login.sign_in!).to eq("rbbot_t")
    expect(client.polls).to eq(2)
    expect(err.string).to include("Open http://overbee.test/cli/logins/BCDF-GHJK", "check it shows BCDF-GHJK", "Signed in.")
    expect(client.credentials.token("http://overbee.test")).to eq("rbbot_t")
  end

  it "says when it expired, or there's no one at a terminal to sign in" do
    login = described_class.new(server.new([:gone]), err: StringIO.new, sleeper: ->(_) {})
    allow(login).to receive(:interactive?).and_return(true)
    expect { login.sign_in! }.to raise_error(RbbotCli::Error, /expired/)
    expect { described_class.new(server.new([]), err: StringIO.new).sign_in! }.to raise_error(RbbotCli::Error, "Not signed in at http://overbee.test. Run rbbot --login in a terminal.")
  end
end
