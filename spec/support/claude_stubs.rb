# Config directories for the fake claude (spec/support/bin/claude), which
# does what a directory's fake.json says: signed in to an account, signed
# out, failing or hanging. Each is a temporary directory, removed after the
# example.
module ClaudeStubs
  # A config directory signed in, with the fake's Pro account changed by
  # account (claude's own keys), or signed out, or with auth: "fail"
  def claude_config_dir(signed_in: true, auth: nil, **account)
    dir = Dir.mktmpdir("claude-config")
    claude_config_dirs << dir
    auth ||= account.transform_keys { |key| key.to_s.camelize(:lower) } if signed_in
    File.write(File.join(dir, "fake.json"), { auth: auth }.compact.to_json)
    dir
  end

  # Changes what a config directory's fake claude answers
  def sign_out_claude(dir)
    File.write(File.join(dir, "fake.json"), "{}")
  end

  # What the fake claude was run with, in a config directory
  def claude_calls(dir)
    path = File.join(dir, "calls.jsonl")
    File.exist?(path) ? File.readlines(path).map { |line| JSON.parse(line) } : []
  end

  def claude_config_dirs
    @claude_config_dirs ||= []
  end
end

RSpec.configure do |config|
  config.include ClaudeStubs
  config.after { claude_config_dirs.each { |dir| FileUtils.rm_rf(dir) } }
end
