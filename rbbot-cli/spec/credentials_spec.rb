RSpec.describe RbbotCli::Credentials do
  subject(:credentials) { described_class.new }

  let(:path) { File.join(RbbotCli.config_dir, "credentials.json") }

  it "keeps a token for each overbee, readable by me alone, and forgets one" do
    credentials.save("https://overbee.mrks.io", "rbbot_a", machine: "frix")
    credentials.save("http://localhost:3335", "rbbot_b", machine: "frix")
    expect(credentials.token("https://overbee.mrks.io")).to eq("rbbot_a")
    expect(File.stat(path).mode & 0o777).to eq(0o600)
    expect(JSON.parse(File.read(path))["http://localhost:3335"]).to include("token" => "rbbot_b", "machine" => "frix", "created_at" => a_string_matching(/\A\d{4}-/))

    credentials.forget("https://overbee.mrks.io")
    expect(credentials.token("https://overbee.mrks.io")).to be_nil
    expect(credentials.token("http://localhost:3335")).to eq("rbbot_b")
  end

  it "says when the file isn't JSON" do
    FileUtils.mkdir_p(File.dirname(path))
    File.write(path, "nope")
    expect { credentials.token("x") }.to raise_error(RbbotCli::Error, /isn't JSON/)
  end
end
