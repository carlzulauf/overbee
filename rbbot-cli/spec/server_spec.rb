RSpec.describe RbbotCli::Server do
  it "is overbee.mrks.io unless --host or RBBOT_HOST says otherwise, a host alone taken as https" do
    expect(described_class.origin(nil, env: {})).to eq("https://overbee.mrks.io")
    expect(described_class.origin(nil, env: { "RBBOT_HOST" => "http://localhost:3335" })).to eq("http://localhost:3335")
    expect(described_class.origin("nax:3336", env: { "RBBOT_HOST" => "elsewhere" })).to eq("https://nax:3336")
    expect(described_class.origin("http://NAX:3336/some/path", env: {})).to eq("http://nax:3336")
    expect(described_class.origin("https://overbee.mrks.io:443", env: {})).to eq("https://overbee.mrks.io")
    expect { described_class.origin("ftp://nax", env: {}) }.to raise_error(RbbotCli::Error, /http or https/)
  end
end
