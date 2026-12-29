# What chat_reply_spec.rb and spec/models/chat_reply/ share: a chat's reply,
# with the model's replies scripted by RubyLLM::TestHelper and its scripts
# run for real, here. Split across files so parallel_rspec can run them at
# once.
require "support/host_ruby"
require "ruby_llm/test_helper"

RSpec.shared_context "a chat reply" do
  include RubyLLM::TestHelper
  include ActiveJob::TestHelper

  let(:directory) { Dir.mktmpdir("rbbot") }
  let(:project) { hosts(:local).projects.create!(key: "scratch", directory: directory) }
  let(:server) { ModelServer.new(name: "frix", base_url: "http://frix:11434/v1", kind: "ollama").tap { |server| server.save!(validate: false) } }
  let(:model) { server.llm_models.create!(model_id: "qwen3:30b", enabled: true, context_length: 32768) }
  # Probed already, so most examples don't run the probe
  let(:environment) { {"hostname" => "local", "os" => "Linux", "kernel" => "Linux", "ruby" => "ruby 4", "user" => "carl", "home" => Dir.home, "directory" => directory, "time" => "now", "skills" => {}} }
  let(:chat) { project.chats.create!(llm_model: model, environment: environment) }

  after { FileUtils.rm_rf(directory) }

  def ask(content)
    chat.ask!(content)
    reply
  end

  def reply
    ChatReply.new(chat.reload).run
    chat.reload
  end

  def last_reply = chat.messages.where(role: "assistant").last
end
