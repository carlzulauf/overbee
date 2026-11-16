# Ollama as frix's answers, for WebMock: its OpenAI model list under /v1, and
# its native API beside it. OpenRouter's, from its real answers, trimmed to
# three models (spec/fixtures/files/openrouter).
module ModelServerStubs
  OPENROUTER = "https://openrouter.ai/api/v1"

  def stub_openrouter(key: "or-key", base_url: OPENROUTER)
    fixture = ->(name) { { status: 200, body: file_fixture("openrouter/#{name}.json").read, headers: { "Content-Type" => "application/json" } } }
    stub_request(:get, "#{base_url}/key").with(headers: { "Authorization" => "Bearer #{key}" }).to_return(json(data: { label: "sk-or-v1-abc...xyz" }))
    %w(providers models).each { |name| stub_request(:get, "#{base_url}/#{name}").to_return(fixture.(name)) }
    stub_request(:get, "#{base_url}/endpoints/zdr").to_return(fixture.("zdr"))
    %w(deepseek/deepseek-v3.2 mistralai/mistral-nemo tencent/hy-mt2-7b).each do |id|
      stub_request(:get, "#{base_url}/models/#{id}/endpoints").to_return(fixture.("endpoints-#{id.split("/").last}"))
    end
  end

  def stub_ollama(root = "http://frix:11434", models: %w(qwen3:30b gemma4:12b), loaded: {}, num_ctx: {})
    stub_request(:get, "#{root}/api/version").to_return(json(version: "0.40.15"))
    stub_request(:get, "#{root}/v1/models").to_return(json(object: "list", data: models.map { |id| { id: id, object: "model" } }))
    stub_request(:get, "#{root}/api/ps").to_return(json(models: loaded.map { |name, length| { name: name, model: name, context_length: length } }))
    stub_request(:get, "#{root}/api/tags").to_return(json(models: models.map do |id|
      { name: id, details: { context_length: 262144 }, capabilities: id.start_with?("gemma") ? %w(completion) : %w(completion tools) }
    end))
    stub_request(:post, "#{root}/api/show").to_return do |request|
      model = JSON.parse(request.body)["model"]
      json(parameters: num_ctx[model] ? "temperature 1\nnum_ctx #{num_ctx[model]}" : "temperature 1")
    end
  end

  def stub_openai(base_url, models:, key: nil)
    request = stub_request(:get, "#{base_url}/models")
    request = request.with(headers: { "Authorization" => "Bearer #{key}" }) if key
    request.to_return(json(data: models))
    stub_request(:get, "#{base_url.sub(%r{/v1\z}, "")}/api/version").to_return(status: 404)
  end

  def json(body)
    { status: 200, body: body.to_json, headers: { "Content-Type" => "application/json" } }
  end
end

RSpec.configure { |config| config.include ModelServerStubs }
