RSpec.describe RbbotCli::Screen do
  let(:io) { StringIO.new }
  let(:screen) { described_class.new(io, RbbotCli::Terminal.new(io, tty: true, width: 20)) }

  before { allow(IO).to receive(:console).and_return(double(winsize: [10, 20])) }

  it "writes finished lines above the region once, and redraws only the region, from where the cursor is" do
    screen.draw(["done"], ["live", "input", "status"], [1, 3])
    expect(io.string).to include("\r\e[Jdone\e[0m\r\nlive\e[0m\r\ninput\e[0m\r\nstatus\e[0m\e[1A\r\e[3C")
    io.truncate(0)
    io.rewind
    screen.draw([], ["live!", "input", "status"], [1, 3])
    expect(io.string).to start_with("\e[?25l\e[1A\r\e[J")
    expect(io.string).not_to include("done")
  end
end
