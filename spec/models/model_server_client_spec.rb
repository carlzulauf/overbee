require "rails_helper"
require "support/model_server_stubs"

RSpec.describe ModelServerClient do
  def client(base_url = "http://frix:11434/v1", **options)
    described_class.new(base_url: base_url, **options)
  end

  it "lists an OpenAI-compatible server's models, sending the key" do
    stub_openai("https://dwarf.example/v1", key: "secret", models: [{ id: "deepseek-v4", object: "model" }])

    listings = client("https://dwarf.example/v1/", api_key: "secret").models
    expect(listings).to eq([described_class::Listing.new(id: "deepseek-v4", name: nil, context_length: nil, max_context_length: nil, supports_tools: nil)])
  end

  it "takes OpenRouter's names, context lengths and tool support from its list, checking the key on its own" do
    key = stub_request(:get, "https://openrouter.ai/api/v1/key").with(headers: { "Authorization" => "Bearer or-key" }).to_return(json(data: {}))
    stub_openai("https://openrouter.ai/api/v1", models: [
      { id: "openai/gpt-5", name: "OpenAI: GPT-5", context_length: 400000, supported_parameters: %w(tools temperature) },
      { id: "some/model", name: "some/model", context_length: 8192, supported_parameters: %w(temperature) },
    ])

    listings = client("https://openrouter.ai/api/v1", api_key: "or-key", kind: "openrouter").models
    expect(listings.map(&:to_h)).to eq([
      { id: "openai/gpt-5", name: "OpenAI: GPT-5", context_length: 400000, max_context_length: nil, supports_tools: true },
      { id: "some/model", name: nil, context_length: 8192, max_context_length: nil, supports_tools: false },
    ])
    expect(key).to have_been_requested
  end

  it "reads an Ollama model's context length from what's loaded, or else its Modelfile, keeping the maximum beside it" do
    stub_ollama(models: %w(qwen3:30b gemma4:12b llama3:8b), loaded: { "qwen3:30b" => 32768 }, num_ctx: { "gemma4:12b" => 16384 })

    listings = client(kind: "ollama").models.index_by(&:id)
    expect(listings.transform_values { |listing| [listing.context_length, listing.max_context_length, listing.supports_tools] }).to eq(
      "qwen3:30b" => [32768, 262144, true], "gemma4:12b" => [16384, 262144, false], "llama3:8b" => [nil, 262144, true],
    )
  end

  it "still lists an Ollama server's models when its native API fails" do
    stub_request(:get, "http://frix:11434/v1/models").to_return(json(data: [{ id: "qwen3:30b" }]))
    stub_request(:any, %r{frix:11434/api/}).to_return(status: 500)

    expect(client(kind: "ollama").models.map(&:id)).to eq(%w(qwen3:30b))
  end

  it "says why there's no list" do
    stub_request(:get, "http://frix:11434/v1/models").to_return(status: 401)
    expect { client(api_key: "bad").models }.to raise_error(described_class::Error, "frix rejected the API key")

    stub_request(:get, "http://frix:11434/v1/models").to_return(status: 404)
    expect { client.models }.to raise_error(described_class::Error, /wasn't found. Is the base URL right/)

    stub_request(:get, "http://frix:11434/v1/models").to_return(status: 200, body: "<html>")
    expect { client.models }.to raise_error(described_class::Error, /didn't answer with JSON/)

    stub_request(:get, "http://frix:11434/v1/models").to_return(json(models: []))
    expect { client.models }.to raise_error(described_class::Error, /isn't an OpenAI-compatible model list/)

    stub_request(:get, "http://frix:11434/v1/models").to_raise(Errno::ECONNREFUSED)
    expect { client.models }.to raise_error(described_class::Error, "Couldn't reach frix: connection refused")

    stub_request(:get, "http://frix:11434/v1/models").to_timeout
    expect { client.models }.to raise_error(described_class::Error, "frix didn't answer in time")
  end

  it "detects a server's kind" do
    stub_request(:get, "http://frix:11434/api/version").to_return(json(version: "0.40.15"))
    stub_request(:get, "https://dwarf.example/api/version").to_return(status: 404)

    expect(described_class.detect_kind("http://frix:11434/v1")).to eq("ollama")
    expect(described_class.detect_kind("http://frix:11434")).to eq("ollama")
    expect(described_class.detect_kind("https://dwarf.example/v1")).to eq("openai")
    expect(described_class.detect_kind("https://openrouter.ai/api/v1")).to eq("openrouter")
  end
end
