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

  describe "OpenRouter" do
    include ActiveJob::TestHelper

    before { stub_openrouter }

    def openrouter
      ModelServer.create!(name: "OpenRouter", base_url: "https://openrouter.ai/api/v1", kind: "openrouter", api_key: "or-key")
    end

    def catalogued
      openrouter.tap { |server| perform_enqueued_jobs }.reload
    end

    it "checks its key, and fetches its catalog in a job, rather than listing its models" do
      server = nil
      expect { server = openrouter }.to have_enqueued_job(ModelCatalogJob)
      expect(server.llm_models).to be_empty
      expect(server.catalog_progress).to eq("Starting")

      perform_enqueued_jobs
      server.reload
      expect(server).to have_attributes(catalog_progress: nil, catalog_error: nil, refreshed_at: be_present)
      expect(server.catalog_models.pluck(:model_id)).to eq(%w(deepseek/deepseek-v3.2 mistralai/mistral-nemo tencent/hy-mt2-7b))
      expect(server.catalog_providers.find_by(slug: "siliconflow")).to have_attributes(name: "SiliconFlow", headquarters: "SG")
      expect(server.catalog_endpoints.where(model_id: "deepseek/deepseek-v3.2").count).to eq(6)
    end

    it "needs a key, and one OpenRouter takes" do
      server = ModelServer.new(name: "OpenRouter", base_url: "https://openrouter.ai/api/v1", kind: "openrouter")
      expect(server.save).to be(false)
      expect(server.errors.full_messages).to eq(["OpenRouter needs an API key"])

      stub_request(:get, "https://openrouter.ai/api/v1/key").with(headers: { "Authorization" => "Bearer bad" }).to_return(status: 401)
      server.api_key = "bad"
      expect(server.save).to be(false)
      expect(server.errors.full_messages).to eq(["openrouter.ai rejected the API key"])
    end

    it "is named OpenRouter, or OpenRouter 2 when that's taken" do
      expect(ModelServer.unused_name("OpenRouter")).to eq("OpenRouter")
      openrouter
      expect(ModelServer.unused_name("OpenRouter")).to eq("OpenRouter 2")
    end

    it "pins to each model those of the providers chosen that offer it with tools, skipping what's configured already" do
      server = catalogued
      added = server.add_catalog_models(%w(deepseek/deepseek-v3.2 mistralai/mistral-nemo), providers: %w(deepinfra siliconflow baidu))

      expect(added.map { |model| [model.model_id, model.providers] }).to eq([
        # baidu's DeepSeek doesn't take tools, and only DeepInfra offers Nemo
        ["deepseek/deepseek-v3.2", %w(deepinfra siliconflow)], ["mistralai/mistral-nemo", %w(deepinfra)],
      ])
      expect(added.first).to have_attributes(enabled: true, name: "DeepSeek: DeepSeek V3.2", context_length: 163840, output_price: 0.8)
      expect(added.first.display_name).to eq("DeepSeek: DeepSeek V3.2 · DeepInfra, SiliconFlow")

      # the same again is skipped, a model with other providers isn't, nor with none
      expect(server.add_catalog_models(%w(deepseek/deepseek-v3.2), providers: %w(siliconflow deepinfra))).to be_empty
      expect(server.add_catalog_models(%w(deepseek/deepseek-v3.2), providers: %w(gmicloud)).map(&:providers)).to eq([%w(gmicloud)])
      expect(server.add_catalog_models(%w(deepseek/deepseek-v3.2)).map(&:providers)).to eq([[]])
      # a provider that doesn't offer it, or a model that isn't there
      expect(server.add_catalog_models(%w(tencent/hy-mt2-7b nope/nope), providers: %w(deepinfra))).to be_empty
      expect(server.reload.model_counts).to eq([4, 4])
    end

    it "keeps to endpoints that keep no data, when asked" do
      server = catalogued
      added = server.add_catalog_models(%w(deepseek/deepseek-v3.2), providers: %w(gmicloud siliconflow), zero_retention: true)
      expect(added.map { |model| [model.providers, model.zero_retention] }).to eq([[%w(siliconflow), true]])
      expect(added.first.provider_options).to eq(provider: { only: %w(siliconflow), allow_fallbacks: false, zdr: true })
      expect(server.add_catalog_models(%w(deepseek/deepseek-v3.2), zero_retention: true).first.provider_options).to eq(provider: { zdr: true })
    end

    it "brings its configured models up to date when the catalog's fetched again" do
      server = catalogued
      pinned = server.add_catalog_models(%w(deepseek/deepseek-v3.2), providers: %w(gmicloud)).first
      unpinned = server.add_catalog_models(%w(mistralai/mistral-nemo)).first
      stub_request(:get, "https://openrouter.ai/api/v1/models/deepseek/deepseek-v3.2/endpoints")
        .to_return(json(data: { id: "deepseek/deepseek-v3.2", endpoints: [] }))

      expect(server.refresh).to be(true)
      expect(pinned.reload).to be_missing
      expect(unpinned.reload).to have_attributes(missing: false, context_length: 131072, output_price: 0.03)
    end

    it "says why the catalog couldn't be fetched" do
      server = openrouter
      stub_request(:get, "https://openrouter.ai/api/v1/models").to_return(status: 503, body: "")
      perform_enqueued_jobs
      expect(server.reload).to have_attributes(catalog_progress: nil, catalog_error: "https://openrouter.ai/api/v1/models answered 503")
    end

    it "deletes its catalog with it" do
      server = catalogued
      server.destroy!
      expect([CatalogModel.count, CatalogProvider.count, CatalogEndpoint.count]).to eq([0, 0, 0])
    end
  end
end
