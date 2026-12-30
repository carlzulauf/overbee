# Everything the repo builds is at the one version in VERSION: the Nix
# packages read it, and bin/release writes it into the manifests that can't.
require "json"
require "bundler"

RSpec.describe "VERSION" do
  root = File.expand_path("..", __dir__)
  read = ->(path) { File.read(File.join(root, path)) }
  version = read.call("VERSION").strip

  it "is X.Y.Z" do
    expect(version).to match(/\A\d+\.\d+\.\d+\z/)
  end

  it "is every manifest's" do
    lock = Bundler::LockfileParser.new(read.call("rbbot-cli/Gemfile.lock"))
    npm_lock = JSON.parse(read.call("desktop/package-lock.json"))
    expect(
      "desktop/package.json" => JSON.parse(read.call("desktop/package.json"))["version"],
      "desktop/package-lock.json" => npm_lock["version"],
      "desktop/package-lock.json's root package" => npm_lock.dig("packages", "", "version"),
      "editor/extension/package.json" => JSON.parse(read.call("editor/extension/package.json"))["version"],
      "rbbot-cli/lib/rbbot_cli/version.rb" => read.call("rbbot-cli/lib/rbbot_cli/version.rb")[/VERSION = "([^"]+)"/, 1],
      "rbbot-cli/Gemfile.lock" => lock.specs.find { it.name == "rbbot-cli" }.version.to_s,
      "rbbot-cli/gemset.nix" => read.call("rbbot-cli/gemset.nix")[/^  rbbot-cli = \{.*?^    version = "([^"]+)";/m, 1]
    ).to eq(
      "desktop/package.json" => version,
      "desktop/package-lock.json" => version,
      "desktop/package-lock.json's root package" => version,
      "editor/extension/package.json" => version,
      "rbbot-cli/lib/rbbot_cli/version.rb" => version,
      "rbbot-cli/Gemfile.lock" => version,
      "rbbot-cli/gemset.nix" => version
    )
  end
end
