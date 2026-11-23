require "rails_helper"

# These run real scripts with this machine's ruby
RSpec.describe Rbbot::Runner do
  let(:host) { hosts(:local) }
  let(:runner) { described_class.new(host, Dir.home) }

  it "runs a script in the directory, returning its output and exit status" do
    result = runner.run(%(puts Dir.pwd\nwarn "oops"\nexit 3\n))
    expect(result.stdout).to eq("#{Dir.home}\n")
    expect(result.stderr).to eq("oops\n")
    expect(result.exit_status).to eq(3)
    expect(result.status).to eq(:ran)
    expect(result.duration).to be > 0
  end

  it "keeps overbee's environment out" do
    stub_const("ENV", ENV.to_h.merge("RAILS_MASTER_KEY" => "secret"))
    expect(runner.run(%(puts ENV.key?("RAILS_MASTER_KEY"))).stdout).to eq("false\n")
  end

  it "streams output as it comes" do
    chunks = []
    runner.run(%($stdout.sync = true\nputs 1\nwarn 2\n)) { |stream, text| chunks << [stream, text] }
    expect(chunks).to contain_exactly([:stdout, "1\n"], [:stderr, "2\n"])
  end

  it "gives output as UTF-8, with ␀ for a NUL, which SQLite would end the SQL at" do
    chunks = []
    result = runner.run(%($stdout.write "a\\0b\\xFFc\\n")) { |_stream, text| chunks << text }
    expect(result.stdout).to eq("a␀b\uFFFDc\n")
    expect(result.stdout.encoding).to eq(Encoding::UTF_8)
    expect(chunks.join).to eq("a␀b\uFFFDc\n")
  end

  it "reads data after __END__" do
    expect(runner.run(%(puts DATA.read\n__END__\nhello\n)).stdout).to eq("hello\n")
  end

  it "requires a prelude before the script, leaving its line numbers alone" do
    result = runner.run(%(puts greeting\nputs __LINE__\n), prelude: %(def greeting = "hi"\n))
    expect(result.stdout).to eq("hi\n2\n")
  end

  it "kills a script at its timeout, with the processes it started" do
    result = described_class.new(host, Dir.home, timeout: 0.5).run(%(puts 1\n$stdout.flush\nsystem("sleep", "30")\n))
    expect(result.status).to eq(:timed_out)
    expect(result.stdout).to eq("1\n")
    expect(result.duration).to be < 5
  end

  it "stops a run from another thread" do
    run = runner.start(%(sleep 30))
    Thread.new {
      sleep 0.3
      run.stop
    }
    result = run.wait
    expect(result.status).to eq(:stopped)
    expect(result.duration).to be < 5
  end

  it "says when the directory isn't there" do
    result = described_class.new(host, "/nonexistent/rbbot").run("puts 1")
    expect(result.exit_status).not_to eq(0)
    expect(result.stderr).to include("/nonexistent/rbbot")
  end

  it "runs over SSH with the script's directory as an argument" do
    command = described_class.new(hosts(:remote), "/home/carl/my project").command
    expect(command.first(1) + command.last(2)).to eq(["ssh", "--", command.last])
    expect(command.last).to start_with("ruby -C /home/carl/my\\ project -e ")
  end
end
