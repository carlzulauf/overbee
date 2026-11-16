require "rails_helper"

RSpec.describe LlmModel do
  def server(name, **attributes)
    # without asking the server for its models
    ModelServer.new(name: name, base_url: "http://#{name.downcase}:11434/v1", kind: "ollama", **attributes).tap { |server| server.save!(validate: false) }
  end

  it "offers only enabled models the server still has, grouped by server in name order" do
    frix, dwarf = server("frix"), server("DwarfStar")
    frix.llm_models.create!(model_id: "qwen", enabled: true)
    frix.llm_models.create!(model_id: "gemma")
    frix.llm_models.create!(model_id: "gone", enabled: true, missing: true)
    dwarf.llm_models.create!(model_id: "deepseek", enabled: true)

    expect(LlmModel.pickable.map(&:model_id)).to eq(%w(deepseek qwen))
    expect(LlmModel.picker_groups.transform_keys(&:name).transform_values { |models| models.map(&:model_id) }).to eq(
      "DwarfStar" => %w(deepseek), "frix" => %w(qwen),
    )
  end

  it "takes a context length set by hand over the server's" do
    model = server("frix").llm_models.create!(model_id: "qwen", context_length: 32768)
    expect(model.effective_context_length).to eq(32768)
    model.update!(context_length_override: 65536)
    expect(model.effective_context_length).to eq(65536)
    expect(model.update(context_length_override: 0)).to be(false)
  end

  it "gives a client what it needs to reach the model" do
    model = server("frix", api_key: "secret").llm_models.create!(model_id: "qwen")

    expect(model.endpoint.to_h).to eq(base_url: "http://frix:11434/v1", api_key: "secret", model_id: "qwen", kind: "ollama")
  end

  it "writes token counts short" do
    expect([262144, 131072, 200000, 400000, 1048576, 4096, 512].map { |count| LlmModel.short_tokens(count) }).to eq(
      %w(256k 128k 200k 400k 1M 4k 512),
    )
  end
end
