require "rails_helper"

RSpec.describe Rbbot::Probe do
  let(:context) { Rbbot::Context.new(host: hosts(:local), directory: Rails.root.to_s) }

  it "asks the host what it's like, and lists its skills" do
    environment = described_class.run(context)
    expect(environment).to include("hostname" => Socket.gethostname, "directory" => Rails.root.to_s, "home" => Dir.home)
    expect(environment["ruby"]).to start_with("ruby ")
    expect(environment["git"]["branch"]).to be_present
    expect(environment["skills"].keys).to eq(%w[user project])
    expect(Script.last).to have_attributes(tool: "probe", status: "ran")
  end

  it "says so when it can't run" do
    context = Rbbot::Context.new(host: hosts(:local), directory: "/nonexistent/rbbot")
    expect(described_class.run(context)).to include("error" => a_string_including("/nonexistent/rbbot"), "skills" => {})
  end

  it "writes the system prompt's section" do
    prompt = described_class.prompt(
      "hostname" => "nax", "os" => "NixOS 26.05", "kernel" => "Linux 6.12 x86_64", "ruby" => "ruby 4.0.7",
      "user" => "carl", "home" => "/home/carl", "directory" => "/home/carl/projects/overbee", "time" => "2026-11-15T18:00:00-06:00",
      "git" => {"branch" => "main", "status" => " M app.rb\n", "changes" => 1}
    )
    expect(prompt).to eq(<<~TEXT.chomp)
      ## Environment

      - Host: nax, NixOS 26.05 (Linux 6.12 x86_64)
      - Ruby: ruby 4.0.7
      - User: carl, home /home/carl
      - Working directory: /home/carl/projects/overbee
      - Time: 2026-11-15T18:00:00-06:00
      - Git: on main, with 1 changed file:
        ```
         M app.rb
        ```
    TEXT
  end
end
