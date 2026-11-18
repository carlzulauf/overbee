# Config directories for the fake claude (spec/support/bin/claude), which
# does what a directory's fake.json says: signed in to an account, signed
# out, failing or hanging, and for a reply, which recorded stream it replays
# and how. Each is a temporary directory, removed after the example.
module ClaudeStubs
  # A config directory signed in, with the fake's Pro account changed by
  # account (claude's own keys), or signed out, or with auth: "fail"
  def claude_config_dir(signed_in: true, auth: nil, **account)
    dir = Dir.mktmpdir("claude-config")
    claude_config_dirs << dir
    auth ||= account.transform_keys { |key| key.to_s.camelize(:lower) } if signed_in
    write_fake_claude(dir, { auth: auth }.compact)
    dir
  end

  # Changes what a config directory's fake claude answers
  def sign_out_claude(dir)
    write_fake_claude(dir, fake_claude(dir).except("auth"))
  end

  # What a reply's fake claude replays: a stream from
  # spec/fixtures/files/claude/, changed as options say (see the fake)
  def claude_replies(dir, stream, **options)
    write_fake_claude(dir, fake_claude(dir).merge("stream" => stream.to_s, **options.stringify_keys))
  end

  # What the fake claude was run with, in a config directory
  def claude_calls(dir)
    path = File.join(dir, "calls.jsonl")
    File.exist?(path) ? File.readlines(path).map { |line| JSON.parse(line) } : []
  end

  # A Claude server, signed in at a config directory of the fake's
  def claude_server(dir = claude_config_dir)
    ModelServer.create!(name: ModelServer.unused_name("Claude"), kind: "claude", config_dir: dir)
  end

  # One of its models, enabled
  def claude_model(server = claude_server, model_id: "claude-sonnet-5-5")
    server.llm_models.find_by!(model_id: model_id).tap { |model| model.update!(enabled: true) }
  end

  # The tool results the fake claude gave the model, in a config directory,
  # each as {"tool_use_id", "content", "is_error"}, content being the text
  def claude_tool_results(dir)
    path = File.join(dir, "tool_results.jsonl")
    return [] unless File.exist?(path)
    File.readlines(path).map do |line|
      block = JSON.parse(line)
      content = block["content"]
      block.merge("content" => content.is_a?(Array) ? content.map { |part| part["text"] }.join("\n") : content)
    end
  end

  def claude_config_dirs
    @claude_config_dirs ||= []
  end

  private

  def fake_claude(dir)
    JSON.parse(File.read(File.join(dir, "fake.json")))
  end

  def write_fake_claude(dir, script)
    File.write(File.join(dir, "fake.json"), script.to_json)
  end
end

RSpec.configure do |config|
  config.include ClaudeStubs
  config.after { claude_config_dirs.each { |dir| FileUtils.rm_rf(dir) } }
end
