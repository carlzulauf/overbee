require "rails_helper"

RSpec.describe Rbbot::Transfer do
  let(:directory) { Dir.mktmpdir("rbbot-transfer") }
  let(:host) { hosts(:local) }
  let(:transfer) { described_class.new(host, directory) }
  let(:bytes) { Random.bytes(200_000) }

  after { FileUtils.rm_rf(directory) }

  def path(name) = File.join(directory, name)

  it "copies a file off the host, streamed" do
    File.binwrite(path("a.bin"), bytes)
    to = StringIO.new(+"".b)
    result = transfer.download("a.bin", to:, limit: 1.megabyte)
    expect(result).to be_success
    expect(result.bytes).to eq(200_000)
    expect(to.string).to eq(bytes)
  end

  it "refuses a file over the limit, or one that isn't there" do
    File.binwrite(path("a.bin"), bytes)
    expect(transfer.download("a.bin", to: StringIO.new, limit: 1000).stderr).to eq("a.bin is 0.2 MB, over the 1000 Bytes an attachment can be")
    expect(described_class.new(host, directory).download("nope", to: StringIO.new, limit: 1000).stderr).to eq("nope isn't a file")
  end

  it "copies a file onto the host, making its directory, and says where it went" do
    result = transfer.upload("sub/b.bin", from: StringIO.new(bytes), size: bytes.bytesize)
    expect(result).to be_success
    expect(result.output.strip).to eq(path("sub/b.bin"))
    expect(File.binread(path("sub/b.bin"))).to eq(bytes)
  end

  it "doesn't write a file that came through cut short" do
    result = transfer.upload("b.bin", from: StringIO.new(bytes), size: bytes.bytesize + 1)
    expect(result).not_to be_success
    expect(result.stderr).to eq("b.bin came through cut short, so it wasn't written")
    expect(Dir.children(directory)).to be_empty
  end

  it "doesn't start once it's stopped" do
    transfer.stop
    expect(transfer.download("a.bin", to: StringIO.new, limit: 10).status).to eq(:stopped)
  end

  it "writes the path into the script as Ruby that reads back the same" do
    source = described_class.download_source(%(a "b" \#{c} LIMIT.png), limit: 10)
    expect(source).to start_with(%(path = File.expand_path("a \\"b\\" \\\#{c} LIMIT.png")\n))
    expect(source).to include("if size > 10\n")
  end

  # ssh as a stand-in that runs the command line it's given in a shell,
  # as the remote end would
  describe "over SSH" do
    let(:host) { hosts(:remote) }

    before do
      ssh = path("ssh")
      File.write(ssh, "#!/bin/sh\nshift\nexec sh -c \"$1\"\n")
      File.chmod(0o755, ssh)
      allow(RbbotRuby).to receive(:on).and_return(nil)
      allow(host).to receive(:command) { |*argv| [ssh, "--", Shellwords.join(argv)] }
    end

    it "copies both ways, whatever the path" do
      name = %(it's a "file" $(touch x).bin)
      expect(transfer.upload(name, from: StringIO.new(bytes), size: bytes.bytesize)).to be_success
      expect(File.binread(path(name))).to eq(bytes)
      to = StringIO.new(+"".b)
      expect(described_class.new(host, directory).download(name, to:, limit: 1.megabyte)).to be_success
      expect(to.string).to eq(bytes)
      expect(File).not_to exist(path("x"))
    end
  end
end
