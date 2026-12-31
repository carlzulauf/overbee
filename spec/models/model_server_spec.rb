require "rails_helper"
require "support/model_server_stubs"
require "support/claude_stubs"

RSpec.describe ModelServer do
  def ids(server)
    server.llm_models.reload.map { |model| [model.model_id, model.enabled?, model.missing?] }
  end

  it "finds an Ollama server's kind and API, and fetches its models, all disabled" do
    stub_ollama(loaded: {"qwen3:30b" => 32768})

    server = ModelServer.create!(name: " frix ", base_url: "http://frix:11434/")
    expect(server).to have_attributes(name: "frix", base_url: "http://frix:11434/v1", kind: "ollama")
    expect(server.refreshed_at).to be_present
    expect(ids(server)).to eq([["gemma4:12b", false, false], ["qwen3:30b", false, false]])
    expect(server.llm_models.find_by(model_id: "qwen3:30b")).to have_attributes(context_length: 32768, max_context_length: 262144, supports_tools: true)
    expect(server.model_counts).to eq([0, 2])
  end

  it "keeps its key encrypted" do
    stub_openai("https://dwarf.example/v1", key: "secret", models: [{id: "deepseek-v4"}])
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
    expect(server.errors.attribute_names).to eq(%i[name base_url])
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
    stub_ollama(models: %w[a b c])
    server = ModelServer.create!(name: "frix", base_url: "http://frix:11434/v1")
    server.llm_models.where(model_id: %w[a b]).update_all(enabled: true)

    stub_ollama(models: %w[a c d])
    expect(server.refresh).to be(true)
    expect(ids(server)).to eq([["a", true, false], ["c", false, false], ["d", false, false], ["b", true, true]])
    expect(server.model_counts).to eq([1, 3])

    stub_ollama(models: %w[a b])
    server.refresh
    expect(ids(server)).to eq([["a", true, false], ["b", true, false], ["c", false, true], ["d", false, true]])
  end

  it "keeps a context length learned once, after Ollama stops saying" do
    stub_ollama(models: %w[a], loaded: {"a" => 32768})
    server = ModelServer.create!(name: "frix", base_url: "http://frix:11434/v1")
    stub_ollama(models: %w[a])
    server.refresh
    expect(server.llm_models.first.context_length).to eq(32768)
  end

  it "says why a refresh failed, leaving its models alone" do
    stub_ollama(models: %w[a])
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

  describe "Claude" do
    def claude(dir = claude_config_dir, **attributes)
      ModelServer.create!(name: "Claude (personal)", kind: "claude", config_dir: dir, **attributes)
    end

    it "is a config directory claude is signed in at, keeping its account, with ClaudeCli's models, all disabled" do
      server = claude(claude_config_dir(subscription_type: "team", org_name: "Work"))

      expect(server).to have_attributes(base_url: nil, api_key: nil, kind_name: "Claude subscription", refreshed_at: be_present)
      expect(server.account).to eq("loggedIn" => true, "subscriptionType" => "team", "email" => "me@example.com", "orgName" => "Work",
        "loginExpiresAt" => "2026-12-01T12:00:00.000Z")
      expect(server.auth_status).to have_attributes(plan: "Team", email: "me@example.com", login_expires_at: Time.utc(2026, 12, 1, 12))
      expect(server.llm_models.map { |model| [model.model_id, model.name, model.context_length, model.supports_tools, model.enabled?] }).to eq([
        ["claude-fable-5-2", "Claude Fable 5.2", 1_000_000, true, false], ["claude-haiku-5-5", "Claude Haiku 5.5", 1_000_000, true, false],
        ["claude-opus-5-5", "Claude Opus 5.5", 1_000_000, true, false], ["claude-opus-5-6", "Claude Opus 5.6", 1_000_000, true, false],
        ["claude-sonnet-5-5", "Claude Sonnet 5.5", 1_000_000, true, false], ["claude-sonnet-5-6", "Claude Sonnet 5.6", 1_000_000, true, false]
      ])
      expect { server.client }.to raise_error(ArgumentError)
    end

    it "keeps its directory as typed, ~ and all, and expands it for claude" do
      dir = claude_config_dir
      allow(Dir).to receive(:home).and_return(File.dirname(dir))
      server = claude(" ~/#{File.basename(dir)}/ ")

      expect(server.config_dir).to eq("~/#{File.basename(dir)}")
      expect(claude_calls(dir).sole["env"]["CLAUDE_CONFIG_DIR"]).to eq(dir)
      expect(server.login_command).to eq("CLAUDE_CONFIG_DIR=#{dir} claude auth login")
    end

    it "needs the whole directory to be one path, on one line" do
      %w[~ ~/.claude-work /srv/claude].each do |dir|
        server = ModelServer.new(name: "Claude", kind: "claude", config_dir: dir)
        server.validate
        expect(server.errors[:config_dir]).to be_empty
      end
      server = ModelServer.new(name: "Claude", kind: "claude", config_dir: "/tmp/claude\ntouch /tmp/x")
      expect(server).not_to be_valid
      expect(server.errors[:config_dir]).to eq(["is a path from / or ~"])
    end

    it "needs a directory from / or ~, and asks claude nothing without one" do
      server = ModelServer.new(name: "Claude", kind: "claude", config_dir: "claude-personal")
      expect(server).not_to be_valid
      expect(server.errors.full_messages).to eq(["Config directory is a path from / or ~"])
      server.config_dir = ""
      expect(server).not_to be_valid
      expect(server.errors.full_messages).to eq(["Config directory can't be blank"])
    end

    it "isn't saved signed out, and says how to sign in" do
      dir = claude_config_dir(signed_in: false)
      server = ModelServer.new(name: "Claude", kind: "claude", config_dir: dir)

      expect(server.save).to be(false)
      expect(server.errors.full_messages).to eq(["Claude isn't signed in at #{dir}"])
      expect(server).to be_signed_out
      expect(server.login_command).to eq("CLAUDE_CONFIG_DIR=#{dir} claude auth login")
      expect(ModelServer.count).to eq(0)
    end

    it "isn't saved when claude fails" do
      server = ModelServer.new(name: "Claude", kind: "claude", config_dir: claude_config_dir(auth: "fail"))
      expect(server.save).to be(false)
      expect(server.errors.full_messages).to eq(["claude auth status failed: Error: something broke"])
      expect(server).not_to be_signed_out
    end

    it "asks claude again only when the directory changes" do
      dir = claude_config_dir
      server = claude(dir)
      sign_out_claude(dir)
      server.update!(name: "Claude (work)")
      expect(claude_calls(dir).size).to eq(1)

      other = claude_config_dir(signed_in: false)
      expect(server.update(config_dir: other)).to be(false)
      expect(server.errors.full_messages).to eq(["Claude isn't signed in at #{other}"])
    end

    it "asks claude again on refresh, keeping a context length a reply learned" do
      dir = claude_config_dir
      server = claude(dir)
      sonnet = server.llm_models.find_by!(model_id: "claude-sonnet-5-5")
      sonnet.update!(enabled: true, context_length: 200_000)
      server.llm_models.find_by!(model_id: "claude-opus-5-5").update!(missing: true)
      server.llm_models.create!(model_id: "claude-gone-1")
      File.write(File.join(dir, "fake.json"), {auth: {subscriptionType: "max"}}.to_json)

      expect(server.refresh).to be(true)
      expect(server.reload.auth_status.plan).to eq("Max")
      expect(ids(server)).to eq([["claude-fable-5-2", false, false], ["claude-haiku-5-5", false, false], ["claude-opus-5-5", false, false], ["claude-opus-5-6", false, false],
        ["claude-sonnet-5-5", true, false], ["claude-sonnet-5-6", false, false], ["claude-gone-1", false, true]])
      expect(sonnet.reload.context_length).to eq(200_000)
    end

    it "says on refresh when it's been signed out, and keeps that for its page" do
      dir = claude_config_dir
      server = claude(dir)
      sign_out_claude(dir)

      expect(server.refresh).to be(false)
      expect(server.errors.full_messages).to eq(["Claude isn't signed in at #{dir}"])
      expect(server.reload).to be_signed_out
      expect(server.llm_models.count).to eq(6)
    end

    it "says on refresh when claude fails, leaving its account alone" do
      dir = claude_config_dir
      server = claude(dir)
      File.write(File.join(dir, "fake.json"), {auth: "fail"}.to_json)

      expect(server.refresh).to be(false)
      expect(server.errors.full_messages).to eq(["claude auth status failed: Error: something broke"])
      expect(server.reload.auth_status).to be_signed_in
    end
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
      expect(server.catalog_models.pluck(:model_id)).to eq(%w[deepseek/deepseek-v3.2 mistralai/mistral-nemo tencent/hy-mt2-7b])
      expect(server.catalog_providers.find_by(slug: "siliconflow")).to have_attributes(name: "SiliconFlow", headquarters: "SG")
      expect(server.catalog_endpoints.where(model_id: "deepseek/deepseek-v3.2").count).to eq(6)
    end

    it "needs a key, and one OpenRouter takes" do
      server = ModelServer.new(name: "OpenRouter", base_url: "https://openrouter.ai/api/v1", kind: "openrouter")
      expect(server.save).to be(false)
      expect(server.errors.full_messages).to eq(["OpenRouter needs an API key"])

      stub_request(:get, "https://openrouter.ai/api/v1/key").with(headers: {"Authorization" => "Bearer bad"}).to_return(status: 401)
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
      added = server.add_catalog_models(%w[deepseek/deepseek-v3.2 mistralai/mistral-nemo], providers: %w[deepinfra siliconflow baidu])

      expect(added.map { |model| [model.model_id, model.providers] }).to eq([
        # baidu's DeepSeek doesn't take tools, and only DeepInfra offers Nemo
        ["deepseek/deepseek-v3.2", %w[deepinfra siliconflow]], ["mistralai/mistral-nemo", %w[deepinfra]]
      ])
      expect(added.first).to have_attributes(enabled: true, name: "DeepSeek: DeepSeek V3.2", context_length: 163840, output_price: 0.8)
      expect(added.first.display_name).to eq("DeepSeek: DeepSeek V3.2 · DeepInfra, SiliconFlow")

      # the same again is skipped, a model with other providers isn't, nor with none
      expect(server.add_catalog_models(%w[deepseek/deepseek-v3.2], providers: %w[siliconflow deepinfra])).to be_empty
      expect(server.add_catalog_models(%w[deepseek/deepseek-v3.2], providers: %w[gmicloud]).map(&:providers)).to eq([%w[gmicloud]])
      expect(server.add_catalog_models(%w[deepseek/deepseek-v3.2]).map(&:providers)).to eq([[]])
      # a provider that doesn't offer it, or a model that isn't there
      expect(server.add_catalog_models(%w[tencent/hy-mt2-7b nope/nope], providers: %w[deepinfra])).to be_empty
      expect(server.reload.model_counts).to eq([4, 4])
    end

    it "keeps to endpoints that keep no data, when asked" do
      server = catalogued
      added = server.add_catalog_models(%w[deepseek/deepseek-v3.2], providers: %w[gmicloud siliconflow], zero_retention: true)
      expect(added.map { |model| [model.providers, model.zero_retention] }).to eq([[%w[siliconflow], true]])
      expect(added.first.provider_options).to eq(provider: {only: %w[siliconflow], allow_fallbacks: false, zdr: true})
      expect(server.add_catalog_models(%w[deepseek/deepseek-v3.2], zero_retention: true).first.provider_options).to eq(provider: {zdr: true})
    end

    it "brings its configured models up to date when the catalog's fetched again" do
      server = catalogued
      pinned = server.add_catalog_models(%w[deepseek/deepseek-v3.2], providers: %w[gmicloud]).first
      unpinned = server.add_catalog_models(%w[mistralai/mistral-nemo]).first
      stub_request(:get, "https://openrouter.ai/api/v1/models/deepseek/deepseek-v3.2/endpoints")
        .to_return(json(data: {id: "deepseek/deepseek-v3.2", endpoints: []}))

      expect(server.refresh).to be(true)
      expect(pinned.reload).to be_missing
      expect(unpinned.reload).to have_attributes(missing: false, context_length: 131072, output_price: 0.03)
    end

    it "gives a model pinned to several providers the longest context of theirs, as OpenRouter routes to whichever fits" do
      server = catalogued
      server.catalog_endpoints.where(model_id: "deepseek/deepseek-v3.2", provider_slug: "siliconflow").update_all(context_length: 65536)
      added = server.add_catalog_models(%w[deepseek/deepseek-v3.2], providers: %w[deepinfra siliconflow])
      expect(added.first).to have_attributes(providers: %w[deepinfra siliconflow], context_length: 163840)
    end

    it "brings its configured models up to date even when one's invalid otherwise, as by a slug from before they were cut short" do
      server = catalogued
      model = server.add_catalog_models(%w[mistralai/mistral-nemo]).first
      model.update_columns(slug: "x" * 100, context_length: 1)

      expect(server.refresh).to be(true)
      expect(server.reload).to have_attributes(catalog_progress: nil, catalog_error: nil)
      expect(model.reload).to have_attributes(context_length: 131072, slug: "x" * 100)
    end

    it "stops saying it's fetching when saving the catalog fails, keeping the one it had" do
      server = catalogued
      allow(CatalogModel).to receive(:insert_all!).and_raise(ActiveRecord::StatementInvalid, "disk full")

      expect { server.refresh }.to raise_error(ActiveRecord::StatementInvalid)
      expect(server.reload).to have_attributes(catalog_progress: nil, catalog_error: "Couldn't save the catalog: disk full")
      expect(server).not_to be_catalog_refreshing
      expect(server.catalog_models.count).to eq(3)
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
