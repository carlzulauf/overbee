require "rails_helper"
require "support/model_server_stubs"
require "support/claude_stubs"

RSpec.describe "the Models page", type: :request do
  def sign_in
    auth = OmniAuth::AuthHash.new(
      provider: "underbee", uid: "user-1",
      credentials: {token: "access", refresh_token: "refresh", expires_in: 3600},
      extra: {raw_info: {"name" => "Carl", "email" => "carl@example.com", "role" => "admin"}}
    )
    OmniAuth.config.test_mode = true
    OmniAuth.config.mock_auth[:underbee] = auth
    Rails.application.env_config["omniauth.auth"] = auth
    get "/auth/underbee/callback"
  end

  def page
    Nokogiri::HTML(response.body)
  end

  def add_frix
    stub_ollama(models: %w[qwen3:30b gemma4:12b], loaded: {"qwen3:30b" => 32768})
    post "/models/servers", params: {model_server: {name: "frix", base_url: "http://frix:11434", kind: "", api_key: ""}}
    ModelServer.find_by!(name: "frix")
  end

  before { sign_in }

  it "is linked from the account menu" do
    get "/"
    expect(page.at_css("#account-menu a[href='/models']").text).to eq("Models")
  end

  it "offers to add a server when there are none" do
    get "/models"
    expect(response).to have_http_status(:ok)
    expect(page.text).to include("None yet")
    expect(page.at_css("[popover]#new-model-server form[action='/models/servers']")).to be_present
  end

  it "adds a server, fetching its models disabled, and shows them" do
    server = add_frix

    expect(response).to redirect_to("/models/servers/#{server.id}")
    follow_redirect!
    expect(page.text).to include("Added frix, with 2 models, all disabled")
    expect(page.at_css("a[aria-current=page]").css("span").map(&:text)).to eq(["frix", "Ollama", "0 / 2"])
    rows = page.css("li.list-row[data-model-list-target=row]")
    expect(rows.map { |row| row.at_css(".font-medium").text }).to eq(%w[gemma4:12b qwen3:30b])
    expect(rows.map { |row| row.at_css("input[type=checkbox]")["checked"] }).to eq([nil, nil])
    expect(rows.map { |row| row.at_css("button[popovertarget^=context_]").text.squish }).to eq(["max 256k · compacts at 200k", "32k · compacts at 24k"])
  end

  it "shows the first server at /models" do
    server = add_frix
    get "/models"
    expect(page.at_css("#model-server-name").text).to eq(server.name)
  end

  it "doesn't save a server that can't be reached, and the form says why" do
    stub_request(:get, %r{frix:11434}).to_raise(Errno::ECONNREFUSED)
    post "/models/servers", params: {model_server: {name: "frix", base_url: "http://frix:11434/v1", kind: "ollama"}}

    expect(response).to have_http_status(:unprocessable_content)
    expect(ModelServer.count).to eq(0)
    form = page.at_css("[popover]#new-model-server[data-controller=show-popover]")
    expect(form.at_css("[role=alert]").text).to eq("Couldn't reach frix: connection refused")
    expect(form.at_css("input[name='model_server[base_url]']")["value"]).to eq("http://frix:11434/v1")
  end

  it "enables a model, sending back its row and the server's counts" do
    server = add_frix
    model = server.llm_models.find_by!(model_id: "qwen3:30b")

    patch "/models/#{model.id}", params: {llm_model: {enabled: "1"}}, as: :turbo_stream
    expect(model.reload).to be_enabled
    streams = page.css("turbo-stream")
    expect(streams.map { |stream| [stream["action"], stream["target"]] }).to eq([
      ["replace", "llm_model_#{model.id}"], ["replace", "item_model_server_#{server.id}"], ["replace", "model-roles"], ["append", "toasts"]
    ])
    expect(streams[1].text.squish).to include("1 / 2")
    expect(LlmModel.pickable).to eq([model])

    patch "/models/#{model.id}", params: {llm_model: {enabled: "0"}}
    expect(response).to redirect_to("/models/servers/#{server.id}")
    expect(model.reload).not_to be_enabled
  end

  it "sets a model's context length by hand, and clears it" do
    model = add_frix.llm_models.find_by!(model_id: "gemma4:12b")

    patch "/models/#{model.id}", params: {llm_model: {context_length_override: "65536"}}, as: :turbo_stream
    expect(model.reload.effective_context_length).to eq(65536)
    expect(page.at_css("turbo-stream[target=llm_model_#{model.id}] button[popovertarget^=context_]").text.squish).to eq("64k* · compacts at 49k")

    patch "/models/#{model.id}", params: {llm_model: {context_length_override: "-1"}}, as: :turbo_stream
    expect(page.at_css("turbo-stream[target=toasts] [role=alert]").text).to include("must be greater than 0")
    expect(model.reload.context_length_override).to eq(65536)

    patch "/models/#{model.id}", params: {llm_model: {context_length_override: ""}}, as: :turbo_stream
    expect(model.reload.context_length_override).to be_nil
  end

  it "sets when a model's chats are compacted, or turns that off, from the context length's form" do
    model = add_frix.llm_models.find_by!(model_id: "gemma4:12b")
    model.update!(context_length: 131_072)

    get "/models/servers/#{model.model_server_id}"
    form = page.at_css("[popover]#context_llm_model_#{model.id} form")
    expect(form.at_css("input[type=checkbox][name='llm_model[auto_compact]']")["checked"]).to eq("checked")
    expect(form.at_css("input[name='llm_model[auto_compact_at]']")["placeholder"]).to eq("99k by default")

    patch "/models/#{model.id}", params: {llm_model: {auto_compact_at: "50000"}}, as: :turbo_stream
    expect(model.reload.auto_compact_threshold).to eq(50_000)
    expect(page.at_css("turbo-stream[target=llm_model_#{model.id}] button[popovertarget^=context_]").text.squish).to eq("128k · compacts at 50k")

    patch "/models/#{model.id}", params: {llm_model: {auto_compact_at: "200000"}}, as: :turbo_stream
    expect(page.at_css("turbo-stream[target=toasts] [role=alert]").text).to include("has to be less than the context length, 128k")

    patch "/models/#{model.id}", params: {llm_model: {auto_compact: "0", auto_compact_at: ""}}, as: :turbo_stream
    expect(model.reload).to have_attributes(auto_compact: false, auto_compact_at: nil, auto_compact_threshold: nil)
    expect(page.at_css("turbo-stream[target=llm_model_#{model.id}] button[popovertarget^=context_]").text.squish).to eq("128k")
  end

  it "gives a model its own lint mode, or the default again, from the same form" do
    model = add_frix.llm_models.find_by!(model_id: "gemma4:12b")
    Setting.lint_mode = "blocking"

    get "/models/servers/#{model.model_server_id}"
    select = page.at_css("[popover]#context_llm_model_#{model.id} form select[name='llm_model[lint_mode]']")
    expect(select.css("option").map { [it.text, it["value"]] }).to eq([["Default (blocking)", ""], ["Blocking", "blocking"], ["Informational", "informational"], ["Disabled", "disabled"]])

    patch "/models/#{model.id}", params: {llm_model: {lint_mode: "disabled"}}, as: :turbo_stream
    expect(model.reload).to have_attributes(lint_mode: "disabled", effective_lint_mode: "disabled")
    expect(page.css("turbo-stream[target=llm_model_#{model.id}] .badge").map(&:text)).to include("lint disabled")

    patch "/models/#{model.id}", params: {llm_model: {lint_mode: "strict"}}, as: :turbo_stream
    expect(model.reload.lint_mode).to eq("disabled")

    patch "/models/#{model.id}", params: {llm_model: {lint_mode: ""}}, as: :turbo_stream
    expect(model.reload).to have_attributes(lint_mode: nil, effective_lint_mode: "blocking")
  end

  it "refreshes a server's models" do
    server = add_frix
    stub_ollama(models: %w[qwen3:30b llama3:8b])

    post "/models/servers/#{server.id}/refresh"
    follow_redirect!
    expect(page.text).to include("Refreshed frix")
    expect(server.llm_models.reload.map { |model| [model.model_id, model.missing?] }).to eq(
      [["llama3:8b", false], ["qwen3:30b", false], ["gemma4:12b", true]]
    )
    expect(page.css(".badge-warning").map(&:text)).to eq(%w[missing])
  end

  it "says why a refresh failed" do
    server = add_frix
    stub_request(:get, "http://frix:11434/v1/models").to_timeout
    post "/models/servers/#{server.id}/refresh"
    follow_redirect!
    expect(page.at_css("[role=alert]").text).to include("Couldn't refresh frix: frix didn't answer in time")
  end

  it "edits a server, keeping its key when the field is left blank, and never showing it" do
    stub_openai("https://dwarf.example/v1", key: "secret", models: [{id: "deepseek-v4"}])
    post "/models/servers", params: {model_server: {name: "DwarfStar", base_url: "https://dwarf.example/v1", kind: "", api_key: "secret"}}
    server = ModelServer.find_by!(name: "DwarfStar")
    expect(server.kind).to eq("openai")

    patch "/models/servers/#{server.id}", params: {model_server: {name: "Dwarf", base_url: "https://dwarf.example/v1", kind: "openai", api_key: ""}}
    expect(server.reload).to have_attributes(name: "Dwarf", api_key: "secret")
    follow_redirect!
    expect(response.body).not_to include("secret")
    expect(page.at_css("#edit-model-server input[name='model_server[api_key]']")["placeholder"]).to eq("Unchanged")

    stub_openai("https://dwarf.example/v1", models: [{id: "deepseek-v4"}])
    patch "/models/servers/#{server.id}", params: {model_server: {name: "Dwarf", base_url: "https://dwarf.example/v1", kind: "openai", api_key: "", clear_api_key: "1"}}
    expect(server.reload.api_key).to be_nil
  end

  it "doesn't save a new key the server rejects" do
    stub_openai("https://dwarf.example/v1", models: [{id: "deepseek-v4"}])
    post "/models/servers", params: {model_server: {name: "DwarfStar", base_url: "https://dwarf.example/v1", kind: "openai"}}
    server = ModelServer.find_by!(name: "DwarfStar")
    stub_request(:get, "https://dwarf.example/v1/models").to_return(status: 401)

    patch "/models/servers/#{server.id}", params: {model_server: {name: "DwarfStar", base_url: "https://dwarf.example/v1", kind: "openai", api_key: "wrong"}}
    expect(response).to have_http_status(:unprocessable_content)
    expect(page.at_css("[popover]#edit-model-server[data-controller=show-popover] [role=alert]").text).to eq("dwarf.example rejected the API key")
    expect(response.body).not_to include("wrong")
    expect(server.reload.api_key).to be_nil
  end

  it "deletes a server and its models" do
    server = add_frix
    delete "/models/servers/#{server.id}"
    expect(response).to redirect_to("/models")
    expect(LlmModel.count).to eq(0)
  end

  it "is not found for an unknown server or model" do
    get "/models/servers/999"
    expect(response).to have_http_status(:not_found)
    patch "/models/999", params: {llm_model: {enabled: "1"}}
    expect(response).to have_http_status(:not_found)
  end

  describe "Claude" do
    def add_claude(dir)
      post "/models/servers", params: {model_server: {kind: "claude", name: "Claude (personal)", config_dir: dir}}
      ModelServer.find_by(kind: "claude")
    end

    it "is added by its own form, asking for a name and claude's config directory" do
      get "/models"
      form = page.at_css("[popover]#new-claude-server form[action='/models/servers']")
      expect(form.at_css("input[type=hidden][name='model_server[kind]']")["value"]).to eq("claude")
      expect(form.css("input:not([type=hidden]):not([type=submit])").map { |input| input["name"] }).to eq(["model_server[name]", "model_server[config_dir]"])
      expect(page.at_css("button[popovertarget=new-claude-server]").text.strip).to eq("Add Claude")
    end

    it "is added signed in, with its models disabled, and its page shows the account" do
      server = add_claude(claude_config_dir(org_name: "Example Organization", login_expires_at: 12.days.from_now.iso8601))

      expect(response).to redirect_to("/models/servers/#{server.id}")
      follow_redirect!
      expect(page.text).to include("Added Claude (personal), with 6 models, all disabled")
      expect(page.at_css("a[aria-current=page]").css("span").map(&:text)).to eq(["Claude (personal)", "Claude subscription", "0 / 6"])
      expect(page.at_css("#model-server-name + p").text).to include("Claude subscription · #{server.config_dir}")
      account = page.at_css("#account_model_server_#{server.id}")
      expect(account.css("dt").map(&:text)).to eq(["Plan", "Email", "Organization", "Login expires"])
      expect(account.css("dd").map { |dd| dd.text.squish }).to eq(["Pro", "me@example.com", "Example Organization", "in 12 days"])
      expect(account.at_css("#usage_limits_model_server_#{server.id}")).to be_nil
      rows = page.css("li.list-row[data-model-list-target=row]")
      expect(rows.map { |row| row.at_css(".font-medium").text }).to eq(["Claude Fable 5.2", "Claude Haiku 5.5", "Claude Opus 5.5", "Claude Opus 5.6", "Claude Sonnet 5.5",
        "Claude Sonnet 5.6"])
      expect(rows.map { |row| row.at_css("button[popovertarget^=context_]").text.squish }).to eq(["1M · compacts at 400k"] * 6)
      expect(page.at_css("[popover]#edit-model-server input[name='model_server[config_dir]']")["value"]).to eq(server.config_dir)
    end

    it "isn't added signed out, and its form shows the command that signs it in" do
      dir = claude_config_dir(signed_in: false)
      expect(add_claude(dir)).to be_nil

      expect(response).to have_http_status(:unprocessable_content)
      form = page.at_css("[popover]#new-claude-server[data-controller=show-popover]")
      expect(form.at_css("[role=alert]").text).to eq("Claude isn't signed in at #{dir}")
      expect(form.at_css(".mockup-code code").text).to eq("CLAUDE_CONFIG_DIR=#{dir} claude auth login")
      expect(form.at_css("a[href='/']").text).to eq("a terminal")
      expect(form.at_css("input[name='model_server[config_dir]']")["value"]).to eq(dir)
      expect(page.at_css("[popover]#new-model-server[data-controller]")).to be_nil
    end

    it "asks claude again on refresh, and shows when it's been signed out" do
      dir = claude_config_dir
      server = add_claude(dir)
      post "/models/servers/#{server.id}/refresh"
      follow_redirect!
      expect(page.text).to include("Refreshed Claude (personal)")

      sign_out_claude(dir)
      post "/models/servers/#{server.id}/refresh"
      follow_redirect!
      expect(page.at_css("[role=alert]").text).to include("Couldn't refresh Claude (personal): Claude isn't signed in at #{dir}")
      account = page.at_css("#account_model_server_#{server.id}")
      expect(account.at_css(".alert-warning").text.squish).to eq("Claude isn't signed in at #{dir}.")
      expect(account.at_css(".mockup-code code").text).to eq("CLAUDE_CONFIG_DIR=#{dir} claude auth login")
    end

    it "is renamed without asking claude, and moved only to a directory signed in" do
      dir = claude_config_dir
      server = add_claude(dir)
      patch "/models/servers/#{server.id}", params: {model_server: {name: "Claude (work)", config_dir: dir}}
      expect(server.reload.name).to eq("Claude (work)")
      expect(claude_calls(dir).size).to eq(1)

      other = claude_config_dir(signed_in: false)
      patch "/models/servers/#{server.id}", params: {model_server: {name: "Claude (work)", config_dir: other}}
      expect(response).to have_http_status(:unprocessable_content)
      form = page.at_css("[popover]#edit-model-server[data-controller=show-popover]")
      expect(form.at_css(".mockup-code code").text).to eq("CLAUDE_CONFIG_DIR=#{other} claude auth login")
      expect(server.reload.config_dir).to eq(dir)
    end
  end

  describe "OpenRouter" do
    include ActiveJob::TestHelper

    before { stub_openrouter }

    def add_openrouter
      post "/models/servers", params: {model_server: {kind: "openrouter", api_key: "or-key", base_url: "https://openrouter.ai/api/v1"}}
      ModelServer.find_by!(kind: "openrouter")
    end

    it "is added by its own form, asking only for the key" do
      get "/models"
      form = page.at_css("[popover]#new-openrouter-server form[action='/models/servers']")
      expect(form.css("input:not([type=hidden]):not([type=submit])").map { |input| input["name"] }).to eq(["model_server[api_key]", "model_server[base_url]"])
      expect(form.at_css("input[type=url]")["value"]).to eq("https://openrouter.ai/api/v1")
      expect(page.at_css("button[popovertarget=new-model-server]").text.strip).to eq("Add Ollama/OpenAI")

      server = nil
      expect { server = add_openrouter }.to have_enqueued_job(ModelCatalogJob)
      expect(server.name).to eq("OpenRouter")
      follow_redirect!
      expect(page.text).to include("Added OpenRouter. Fetching its catalog")
      expect(page.at_css("#catalog_status_model_server_#{server.id}").text.squish).to include("Fetching the catalog: Starting")
      expect(page.at_css("turbo-cable-stream-source")).to be_present
    end

    it "reopens its form with why the key wasn't taken" do
      stub_request(:get, "https://openrouter.ai/api/v1/key").with(headers: {"Authorization" => "Bearer bad"}).to_return(status: 401)
      post "/models/servers", params: {model_server: {kind: "openrouter", api_key: "bad", base_url: "https://openrouter.ai/api/v1"}}
      expect(response).to have_http_status(:unprocessable_content)
      expect(page.at_css("[popover]#new-openrouter-server[data-controller=show-popover] [role=alert]").text).to eq("openrouter.ai rejected the API key")
      expect(page.at_css("[popover]#new-model-server[data-controller]")).to be_nil
    end

    it "gives its page the catalog, as JSON" do
      server = add_openrouter
      perform_enqueued_jobs
      follow_redirect!

      get "/models/servers/#{server.id}/catalog"
      catalog = response.parsed_body
      expect(catalog["providers"].map { |provider| provider["slug"] }).to include("deepinfra", "siliconflow")
      expect(catalog["providers"].find { |provider| provider["slug"] == "deepinfra" }).to eq(
        "slug" => "deepinfra", "name" => "DeepInfra", "headquarters" => "US", "models" => 2, "zero_retention" => 2
      )
      deepseek = catalog["models"].find { |model| model["id"] == "deepseek/deepseek-v3.2" }
      expect(deepseek).to include("name" => "DeepSeek: DeepSeek V3.2", "context_length" => 163840, "tools" => true)
      expect(deepseek["endpoints"]).to include(["siliconflow", 163840, 0.259, 0.8, true, true])

      get "/models/servers/#{server.id}/catalog", headers: {"If-None-Match" => response.headers["ETag"]}
      expect(response).to have_http_status(:not_modified)
    end

    it "configures models with providers pinned, and removes them" do
      server = add_openrouter
      perform_enqueued_jobs

      post "/models/servers/#{server.id}/models", params: {model_ids: %w[deepseek/deepseek-v3.2 mistralai/mistral-nemo], providers: %w[siliconflow gmicloud]}, as: :turbo_stream
      expect(server.llm_models.reload.map { |model| [model.model_id, model.providers, model.enabled?] }).to eq([["deepseek/deepseek-v3.2", %w[gmicloud siliconflow], true]])
      expect(page.css("turbo-stream").map { |stream| [stream["action"], stream["target"]] }).to eq([
        ["replace", "configured_model_server_#{server.id}"], ["replace", "item_model_server_#{server.id}"], ["replace", "model-roles"], ["append", "toasts"]
      ])
      expect(page.at_css("turbo-stream[target=toasts]").text).to include("Added 1 model, skipped 1")
      row = page.at_css("turbo-stream[target=configured_model_server_#{server.id}] li")
      expect(row.css(".badge").map(&:text)).to eq(%w[GMICloud SiliconFlow])
      expect(row.text.squish).to include("DeepSeek: DeepSeek V3.2", "160k", "$0.8/M out")

      post "/models/servers/#{server.id}/models", params: {model_ids: %w[deepseek/deepseek-v3.2], providers: %w[deepinfra]}, as: :turbo_stream
      expect(LlmModel.pickable.map(&:display_name)).to eq(["DeepSeek: DeepSeek V3.2 · GMICloud, SiliconFlow", "DeepSeek: DeepSeek V3.2 · DeepInfra"])

      model = server.llm_models.find_by!(providers: %w[deepinfra])
      chat = hosts(:local).projects.create!(key: "p", directory: "/tmp/p").chats.create!(llm_model: model)
      expect(chat.llm_model_name).to eq("deepseek/deepseek-v3.2 · deepinfra")
      delete "/models/#{model.id}", as: :turbo_stream
      expect(page.at_css("turbo-stream[target=toasts]").text).to include("Removed DeepSeek: DeepSeek V3.2 · DeepInfra")
      expect(server.llm_models.count).to eq(1)
      expect(chat.reload).to have_attributes(llm_model: nil, llm_model_name: "deepseek/deepseek-v3.2 · deepinfra")
    end

    it "refreshes its catalog in a job" do
      server = add_openrouter
      perform_enqueued_jobs
      expect { post "/models/servers/#{server.id}/refresh" }.to have_enqueued_job(ModelCatalogJob).with(server.id)
      follow_redirect!
      expect(page.text).to include("Fetching OpenRouter's catalog")
    end
  end

  it "picks the default and the summarizer below the servers, either of them none, the summarizer enabled for chats or not" do
    frix = add_frix
    gemma, qwen = frix.llm_models.order(:model_id).to_a
    gemma.update!(enabled: true)
    get "/models/servers/#{frix.id}"
    roles = page.at_css("#model-roles form[action='/models/roles']")
    expect(roles.css("select[name=default_model_id] option").map(&:text)).to eq(["None: the last chat's model", gemma.display_name])
    expect(roles.css("select[name=summarizer_model_id] option").map(&:text)).to eq(["None: cut from the first message", gemma.display_name, qwen.display_name])
    expect(page.at_css("[title='Make Default']")).to be_nil

    patch "/models/roles", params: {default_model_id: gemma.id, summarizer_model_id: qwen.id}
    expect(response).to redirect_to("/models")
    expect([gemma.reload.default_model, qwen.reload.summarizer_model]).to eq([true, true])
    expect(LlmModel.summarizer).to eq(qwen)
    get "/models/servers/#{frix.id}"
    expect(page.at_css("select[name=default_model_id] option[selected]").text).to eq(gemma.display_name)
    expect(page.at_css("select[name=summarizer_model_id] option[selected]").text).to eq(qwen.display_name)

    # A disabled model can't be the default
    patch "/models/roles", params: {default_model_id: qwen.id, summarizer_model_id: gemma.id}
    expect([gemma.reload.default_model, qwen.reload.default_model]).to eq([false, false])
    expect([gemma.summarizer_model, qwen.reload.summarizer_model]).to eq([true, false])

    patch "/models/roles", params: {default_model_id: "", summarizer_model_id: ""}
    expect(LlmModel.where(default_model: true).or(LlmModel.where(summarizer_model: true))).to be_empty
    expect(LlmModel.summarizer).to be_nil
  end

  it "shows each model's slug, which can be changed, uniquely" do
    frix = add_frix
    gemma = frix.llm_models.find_by!(model_id: "gemma4:12b")
    get "/models/servers/#{frix.id}"
    expect(page.at_css("button[popovertarget=slug_llm_model_#{gemma.id}]").text).to eq("gemma4-12b")

    patch "/models/#{gemma.id}", params: {llm_model: {slug: "gemma"}}, as: :turbo_stream
    expect(gemma.reload.slug).to eq("gemma")
    patch "/models/#{gemma.id}", params: {llm_model: {slug: "qwen3-30b"}}, as: :turbo_stream
    expect(page.at_css("turbo-stream[target=toasts] [role=alert]").text).to include("Slug has already been taken")
    expect(gemma.reload.slug).to eq("gemma")
  end
end
