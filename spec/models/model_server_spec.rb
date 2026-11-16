require "rails_helper"
require "support/model_server_stubs"

RSpec.describe ModelServer do
  def ids(server)
    server.llm_models.reload.map { |model| [model.model_id, model.enabled?, model.missing?] }
  end

  it "finds an Ollama server's kind and API, and fetches its models, all disabled" do
    stub_ollama(loaded: { "qwen3:30b" => 32768 })

    server = ModelServer.create!(name: " frix ", base_url: "http://frix:11434/")
    expect(server).to have_attributes(name: "frix", base_url: "http://frix:11434/v1", kind: "ollama")
    expect(server.refreshed_at).to be_present
    expect(ids(server)).to eq([["gemma4:12b", false, false], ["qwen3:30b", false, false]])
    expect(server.llm_models.find_by(model_id: "qwen3:30b")).to have_attributes(context_length: 32768, max_context_length: 262144, supports_tools: true)
    expect(server.model_counts).to eq([0, 2])
  end

  it "keeps its key encrypted" do
    stub_openai("https://dwarf.example/v1", key: "secret", models: [{ id: "deepseek-v4" }])
    server = ModelServer.create!(name: "DwarfStar", base_url: "https://dwarf.example/v1", api_key: "secret")

    expect(server.reload.api_key).to eq("secret")
    expect(ModelServer.connection.select_value("SELECT api_key FROM model_servers")).not_to include("secret")
  end

  it "isn't saved when the server can't be reached, or rejects the key" do
    stub_request(:get, "http://frix:11434/api/version").to_raise(Errno::ECONNREFUSED)
    stub_request(:get, "http://frix:11434/models").to_raise(Errno::ECONNREFUSED)
    server = ModelServer.new(name: "frix", base_url: "http://frix:11434")
    expect(server.save).to be(false)
    expect(server.errors.full_messages).to eq(["Couldn't reach frix: connection refused"])

    stub_request(:get, "https://dwarf.example/v1/models").to_return(status: 401)
    server = ModelServer.new(name: "DwarfStar", base_url: "https://dwarf.example/v1", kind: "openai", api_key: "bad")
    expect(server.save).to be(false)
    expect(server.errors.full_messages).to eq(["dwarf.example rejected the API key"])
    expect(ModelServer.count).to eq(0)
  end

  it "doesn't ask a server whose form is wrong anyway" do
    server = ModelServer.new(name: "", base_url: "ftp://frix")
    expect(server).not_to be_valid
    expect(server.errors.attribute_names).to eq(%i(name base_url))
  end

  it "asks again only when the URL, key or kind change" do
    stub_ollama
    server = ModelServer.create!(name: "frix", base_url: "http://frix:11434/v1")
    WebMock.reset!

    server.update!(name: "frix ollama")
    stub_request(:get, "http://frix:11434/v1/models").to_return(status: 401)
    expect(server.update(api_key: "new")).to be(false)
    expect(server.errors.full_messages).to eq(["frix rejected the API key"])
  end

  it "adds new models disabled on refresh, marks gone ones missing, and brings back ones that return" do
    stub_ollama(models: %w(a b c))
    server = ModelServer.create!(name: "frix", base_url: "http://frix:11434/v1")
    server.llm_models.where(model_id: %w(a b)).update_all(enabled: true)

    stub_ollama(models: %w(a c d))
    expect(server.refresh).to be(true)
    expect(ids(server)).to eq([["a", true, false], ["c", false, false], ["d", false, false], ["b", true, true]])
    expect(server.model_counts).to eq([1, 3])

    stub_ollama(models: %w(a b))
    server.refresh
    expect(ids(server)).to eq([["a", true, false], ["b", true, false], ["c", false, true], ["d", false, true]])
  end

  it "keeps a context length learned once, after Ollama stops saying" do
    stub_ollama(models: %w(a), loaded: { "a" => 32768 })
    server = ModelServer.create!(name: "frix", base_url: "http://frix:11434/v1")
    stub_ollama(models: %w(a))
    server.refresh
    expect(server.llm_models.first.context_length).to eq(32768)
  end

  it "says why a refresh failed, leaving its models alone" do
    stub_ollama(models: %w(a))
    server = ModelServer.create!(name: "frix", base_url: "http://frix:11434/v1")
    stub_request(:get, "http://frix:11434/v1/models").to_timeout

    expect(server.refresh).to be(false)
    expect(server.errors.full_messages).to eq(["frix didn't answer in time"])
    expect(ids(server)).to eq([["a", false, false]])
  end

  it "deletes its models with it" do
    stub_ollama
    server = ModelServer.create!(name: "frix", base_url: "http://frix:11434/v1")
    expect { server.destroy }.to change(LlmModel, :count).by(-2)
  end
end
