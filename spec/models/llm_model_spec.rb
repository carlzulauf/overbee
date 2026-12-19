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

    expect(LlmModel.pickable.map(&:model_id)).to eq(%w[deepseek qwen])
    expect(LlmModel.picker_groups.transform_keys(&:name).transform_values { |models| models.map(&:model_id) }).to eq(
      "DwarfStar" => %w[deepseek], "frix" => %w[qwen]
    )
  end

  it "gives the picker's options, each Claude model marked, since its chat picks an effort" do
    server("frix").llm_models.create!(model_id: "qwen", enabled: true)
    claude = server("Claude", kind: "claude", base_url: nil, config_dir: "~/.config/claude-personal")
    opus = claude.llm_models.create!(model_id: "claude-opus-5-5", name: "Claude Opus 5.5", enabled: true)

    expect(LlmModel.picker_options).to eq([
      ["Claude", [["Claude Opus 5.5", opus.id, {data: {claude: true}}]]],
      ["frix", [["qwen", LlmModel.find_by(model_id: "qwen").id]]]
    ])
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

    expect(model.endpoint.to_h).to eq(base_url: "http://frix:11434/v1", api_key: "secret", model_id: "qwen", kind: "ollama", provider_options: {})
  end

  it "has no endpoint on a Claude server, which is reached through claude" do
    claude = ModelServer.new(name: "Claude", kind: "claude", config_dir: "~/.config/claude-personal").tap { |server| server.save!(validate: false) }
    expect { claude.llm_models.create!(model_id: "claude-opus-5-5").endpoint }.to raise_error(ArgumentError, /reached through claude/)
  end

  describe "on OpenRouter" do
    let(:openrouter) { server("OpenRouter", kind: "openrouter", base_url: "https://openrouter.ai/api/v1") }

    before do
      openrouter.catalog_providers.create!(slug: "deepinfra", name: "DeepInfra")
      openrouter.catalog_providers.create!(slug: "fireworks", name: "Fireworks")
    end

    it "can be configured more than once, with different providers pinned" do
      openrouter.llm_models.create!(model_id: "deepseek/deepseek-v4", name: "DeepSeek V4")
      pinned = openrouter.llm_models.create!(model_id: "deepseek/deepseek-v4", name: "DeepSeek V4", providers: %w[deepinfra fireworks])
      expect(openrouter.llm_models.build(model_id: "deepseek/deepseek-v4", providers: %w[deepinfra fireworks])).not_to be_valid
      expect(openrouter.llm_models.build(model_id: "deepseek/deepseek-v4", providers: %w[deepinfra fireworks], zero_retention: true)).to be_valid

      expect(pinned.display_name).to eq("DeepSeek V4 · DeepInfra, Fireworks")
      expect(pinned.label).to eq("deepseek/deepseek-v4 · deepinfra, fireworks")
    end

    it "asks OpenRouter for its pinned providers alone" do
      model = openrouter.llm_models.create!(model_id: "deepseek/deepseek-v4", providers: %w[deepinfra])
      expect(model.endpoint.provider_options).to eq(provider: {only: %w[deepinfra], allow_fallbacks: false})
      expect(openrouter.llm_models.build(model_id: "x").endpoint.provider_options).to eq({})
    end
  end

  it "writes token counts short" do
    expect([262144, 131072, 200000, 400000, 1048576, 4096, 512, 1000000, 2000000, 1050000].map { |count| LlmModel.short_tokens(count) }).to eq(
      %w[256k 128k 200k 400k 1M 4k 512 1M 2M 1.1M]
    )
  end

  describe "slugs" do
    it "gets one from its id when created, with the server's name, then a number, when it's taken, and keeps it" do
      frix, dwarf = server("frix"), server("DwarfStar")
      expect(frix.llm_models.create!(model_id: "qwen3.6:35b").slug).to eq("qwen3.6-35b")
      expect(dwarf.llm_models.create!(model_id: "qwen3.6:35b").slug).to eq("qwen3.6-35b-dwarfstar")
      model = frix.llm_models.create!(model_id: "library/qwen3.6:35b")
      expect(model.slug).to eq("qwen3.6-35b-frix")
      model.update!(name: "Qwen 3.6")
      expect(model.reload.slug).to eq("qwen3.6-35b-frix")
    end

    it "takes one set by hand, of the right characters, unique" do
      frix = server("frix")
      model = frix.llm_models.create!(model_id: "gemma4:12b")
      frix.llm_models.create!(model_id: "qwen3:30b")
      expect(model.update(slug: "gemma")).to be(true)
      expect(model.update(slug: "Gemma 4")).to be(false)
      expect(model.update(slug: "qwen3-30b")).to be(false)
      expect(model.errors[:slug]).to eq(["has already been taken"])
    end
  end

  describe "the default" do
    it "is one model at most, which a new chat starts on while it can be picked" do
      frix = server("frix")
      qwen = frix.llm_models.create!(model_id: "qwen", enabled: true)
      gemma = frix.llm_models.create!(model_id: "gemma", enabled: true)
      expect(LlmModel.default).to eq(gemma)

      qwen.update!(default_model: true)
      expect(LlmModel.default).to eq(qwen)
      gemma.update!(default_model: true)
      expect(qwen.reload.default_model).to be(false)
      expect(LlmModel.default).to eq(gemma)

      gemma.update!(enabled: false)
      expect(LlmModel.default).to eq(qwen)
    end

    it "comes before the last chat's model, while it can be picked" do
      frix = server("frix")
      gemma = frix.llm_models.create!(model_id: "gemma", enabled: true)
      qwen = frix.llm_models.create!(model_id: "qwen", enabled: true)
      hosts(:local).projects.create!(key: "app", directory: "/src/app").chats.create!(llm_model: qwen)
      expect(LlmModel.default).to eq(qwen)
      gemma.update!(default_model: true)
      expect(LlmModel.default).to eq(gemma)
    end
  end

  describe "auto-compaction's threshold" do
    let(:frix) { server("frix") }

    def model_with(**attributes)
      frix.llm_models.create!(model_id: "m#{SecureRandom.hex(3)}", **attributes)
    end

    it "is worked out from the context length: 80% of it, keeping room for the summary, rounded down, at most 400k" do
      {1_000_000 => 400_000, 1_048_576 => 400_000, 262_144 => 200_000, 262_000 => 200_000, 131_072 => 99_000, 32_768 => 24_000}.each do |length, threshold|
        expect(model_with(context_length: length).auto_compact_threshold).to eq(threshold), "#{length} gave #{threshold}"
      end
    end

    it "falls back to an Ollama model's maximum, since frix's server runs it at that, but not another server's" do
      expect(model_with(max_context_length: 262_144).auto_compact_threshold).to eq(200_000)
      expect(model_with(max_context_length: 1_048_576).auto_compact_threshold).to eq(400_000)
      openai = ModelServer.new(name: "lm", base_url: "http://lm/v1", kind: "openai").tap { it.save!(validate: false) }
      expect(openai.llm_models.create!(model_id: "x", max_context_length: 262_144).auto_compact_threshold).to be_nil
    end

    it "is nil with no length to work it out from, or when it's off, and takes one set by hand" do
      expect(model_with.auto_compact_threshold).to be_nil
      model = model_with(context_length: 1_000_000)
      model.update!(auto_compact_at: 250_000)
      expect(model.auto_compact_threshold).to eq(250_000)
      model.update!(auto_compact: false)
      expect(model.auto_compact_threshold).to be_nil
    end

    it "is under the context length, when it's known" do
      model = model_with(context_length: 32_768)
      expect(model.update(auto_compact_at: 40_000)).to be(false)
      expect(model.errors[:auto_compact_at]).to eq(["has to be less than the context length, 32k"])
      expect(model.update(auto_compact_at: 0)).to be(false)
      expect(model.update(auto_compact_at: 20_000)).to be(true)
      expect(model_with.update(auto_compact_at: 5_000_000)).to be(true)
    end

    it "says whether a request fits, with room for the answer" do
      model = model_with(context_length: 1_000_000)
      expect(model.fits?(968_000)).to be(true)
      expect(model.fits?(968_001)).to be(false)
      expect(model_with.fits?(10_000_000)).to be(true)
    end
  end
end
