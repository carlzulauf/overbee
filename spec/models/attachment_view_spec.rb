require "rails_helper"

RSpec.describe AttachmentView do
  let(:project) { hosts(:local).projects.create!(key: "app", directory: "/src/app") }

  def view(filename, body, content_type = "application/octet-stream")
    project.uploads.attach(io: StringIO.new(body), filename:, content_type:, identify: false)
    described_class.new(project.uploads.includes(:blob).order(:id).last)
  end

  it "leaves to the browser what it shows itself" do
    kinds = {"a.png" => "image/png", "a.svg" => "image/svg+xml", "a.mp4" => "video/mp4", "a.mp3" => "audio/mpeg",
             "a.html" => "text/html", "a.xhtml" => "application/xhtml+xml", "a.pdf" => "application/pdf"}
    expect(kinds.map { |name, type| view(name, "data", type).kind }).to eq(%i[image image video audio html html pdf])
  end

  it "is code for text of any type, or none, and Markdown by its name" do
    expect(view("tproj.yml", "a: 1", "text/x-yaml").kind).to eq(:code)
    expect(view("config.fish", "set x 1").kind).to eq(:code)
    expect(view("LICENSE", "é ünïcode").kind).to eq(:code)
    expect(view("empty.txt", "", "text/plain").kind).to eq(:code)
    expect(view("README.MD", "# Hi", "text/markdown").kind).to eq(:markdown)
  end

  it "says why it isn't shown" do
    expect(view("a.zip", "PK\x03\x04\x00", "application/zip").kind).to eq(:binary)
    expect(view("late.dat", "#{"a" * 10_000}\0").kind).to eq(:binary)
    expect(view("a.tiff", "II*\x00", "image/tiff").kind).to eq(:unsupported)
    expect(view("latin1.txt", "caf\xE9 au lait".b, "text/plain").kind).to eq(:unsupported)
  end

  it "shows text under 1 MB, and says a binary file is binary whatever its size" do
    expect(view("a.log", "a" * (1.megabyte - 1)).kind).to eq(:code)
    expect(view("a.log", "a" * 1.megabyte).kind).to eq(:too_big)
    expect(view("a.bin", "\0" * 1.megabyte).kind).to eq(:binary)
  end

  it "takes a character cut short where its first look ends for text, and drops a byte order mark" do
    expect(view("a.txt", "a#{"é" * 5000}").kind).to eq(:code)
    expect(view("a.txt", "\uFEFFhello").text).to eq("hello")
  end
end
