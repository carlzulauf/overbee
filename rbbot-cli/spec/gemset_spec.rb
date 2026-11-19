# gemset.nix, which Nix builds the package from, has every gem of the lock
# at the lock's version: bin/rbbot-cli-lock writes both
require "bundler"

RSpec.describe "gemset.nix" do
  it "matches the lock" do
    root = File.expand_path("..", __dir__)
    lock = Bundler::LockfileParser.new(File.read(File.join(root, "Gemfile.lock")))
    locked = lock.specs.to_h { [it.name, it.version.to_s] }
    gemset = File.read(File.join(root, "gemset.nix")).scan(/^  "?([\w.-]+)"? = \{.*?^    version = "([^"]+)";/m).to_h
    expect(gemset).to eq(locked)
  end
end
