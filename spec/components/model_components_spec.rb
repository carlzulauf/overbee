require "rails_helper"

RSpec.describe "the Models page's components", type: :component do
  # a server saved without asking it for its models
  let(:server) do
    ModelServer.new(name: "frix", base_url: "http://frix:11434/v1", kind: "ollama", api_key: "secret", refreshed_at: 5.minutes.ago)
      .tap { |server| server.save!(validate: false) }
  end

  describe LlmModelRowComponent do
    it "toggles a model straight from its switch, and opens its context length's form" do
      model = server.llm_models.create!(model_id: "qwen3:30b", enabled: true, context_length: 32768)
      page = render_inline(LlmModelRowComponent.new(model: model))

      row = page.at_css("li#llm_model_#{model.id}[data-model-list-target=row]")
      expect(row["data-search"]).to eq("qwen3:30b qwen3-30b")
      toggle = row.at_css("form[action='/models/#{model.id}'] input[type=checkbox].toggle")
      expect(toggle["checked"]).to eq("checked")
      expect(toggle["data-action"]).to eq("model-list#submit")
      expect(row.at_css("button[popovertarget=context_llm_model_#{model.id}]").text.squish).to eq("32k · compacts at 24k")
      form = row.at_css("[popover]#context_llm_model_#{model.id} form")
      expect(form.at_css("input[name='llm_model[context_length_override]']")["placeholder"]).to eq("32768")
      expect(form.text).to include("Blank uses the server's, 32,768")
    end

    it "marks a length set by hand, the model's maximum when that's all that's known, and nothing known" do
      [
        [{context_length: 32768, context_length_override: 65536}, "64k* · compacts at 49k"],
        [{max_context_length: 262144}, "max 256k · compacts at 200k"],
        [{context_length: 32768, auto_compact: false}, "32k"],
        [{}, "—"]
      ].each_with_index do |(attributes, label), index|
        model = server.llm_models.create!(model_id: "m#{index}", **attributes)
        expect(render_inline(LlmModelRowComponent.new(model: model)).at_css("button[popovertarget^=context_]").text.squish).to eq(label)
      end
    end

    it "shows a display name over the id, and badges a missing model and one without tools" do
      model = server.llm_models.create!(model_id: "openai/gpt-5", name: "OpenAI: GPT-5", missing: true, supports_tools: false)
      page = render_inline(LlmModelRowComponent.new(model: model))

      expect(page.at_css(".font-medium").text).to eq("OpenAI: GPT-5")
      expect(page.css(".badge").map(&:text)).to eq(["missing", "no tools"])
      expect(page.at_css("li")["data-search"]).to eq("openai/gpt-5 openai: gpt-5 gpt-5")
    end
  end

  describe LlmModelListComponent do
    it "heads the models with the server and its refresh, edit and delete buttons, and a filter box" do
      server.llm_models.create!(model_id: "b")
      server.llm_models.create!(model_id: "a")
      page = render_inline(LlmModelListComponent.new(server: server))

      expect(page.at_css("h2").text).to eq("frix")
      expect(page.at_css("[title]").text).to include("Ollama · http://frix:11434/v1")
      expect(page.css("form").map { |form| form["action"] }).to include("/models/servers/#{server.id}/refresh", "/models/servers/#{server.id}")
      expect(page.at_css("input[type=search][data-action='input->model-list#filter']")).to be_present
      expect(page.css("li.list-row .font-medium").map(&:text)).to eq(%w[a b])
      expect(page.at_css("[popover]#edit-model-server:not([data-controller])")).to be_present
    end

    it "says when the server has no models" do
      expect(render_inline(LlmModelListComponent.new(server: server)).text).to include("The server lists no models.")
    end
  end

  describe ModelServerFormComponent do
    it "adds a server, its kind detected unless chosen" do
      page = render_inline(ModelServerFormComponent.new(server: ModelServer.new))

      expect(page.at_css("button[popovertarget=new-model-server]").text.strip).to eq("Add Ollama/OpenAI")
      form = page.at_css("[popover]#new-model-server form[action='/models/servers']")
      # OpenRouter has a form of its own
      expect(form.css("select option").map(&:text)).to eq(["Detect", "Ollama", "OpenAI-compatible"])
      expect(form.at_css("input[type=password]")["placeholder"]).to eq("optional")
      expect(form.css("input[type=checkbox]")).to be_empty
    end

    it "edits a server without showing its key, which can be removed" do
      page = render_inline(ModelServerFormComponent.new(server: server))

      expect(page.at_css("button[popovertarget=edit-model-server]")["aria-label"]).to eq("Edit frix")
      form = page.at_css("form[action='/models/servers/#{server.id}']")
      expect(form.at_css("input[name=_method]")["value"]).to eq("patch")
      expect(form.at_css("input[type=password]").to_h.slice("value", "placeholder")).to eq("value" => "", "placeholder" => "Unchanged")
      expect(page.to_html).not_to include("secret")
      expect(form.at_css("input[type=checkbox][name='model_server[clear_api_key]']")).to be_present
    end

    it "opens itself with the reason a server wasn't saved" do
      new_server = ModelServer.new(name: "frix", base_url: "http://frix:1")
      new_server.errors.add(:base, "Couldn't reach frix: connection refused")
      page = render_inline(ModelServerFormComponent.new(server: new_server, open: true))

      expect(page.at_css("[popover][data-controller=show-popover] [role=alert]").text).to eq("Couldn't reach frix: connection refused")
      expect(page.at_css("input[type=url]")["value"]).to eq("http://frix:1")
    end
  end

  describe ModelServerListComponent do
    it "lists the servers with their counts, marking the chosen one" do
      server.llm_models.create!(model_id: "a", enabled: true)
      server.llm_models.create!(model_id: "b")
      server.llm_models.create!(model_id: "gone", enabled: true, missing: true)
      other = ModelServer.new(name: "DwarfStar", base_url: "https://dwarf.example/v1", kind: "openai").tap { |s| s.save!(validate: false) }
      page = render_inline(ModelServerListComponent.new(servers: ModelServer.ordered, current: server))

      links = page.css("ul.menu a")
      expect(links.map { |link| link.css("span").map(&:text) }).to eq([["DwarfStar", "OpenAI-compatible", "0 / 0"], ["frix", "Ollama", "1 / 2"]])
      expect(links.map { |link| link["href"] }).to eq(["/models/servers/#{other.id}", "/models/servers/#{server.id}"])
      expect(page.css("a.menu-active").map(&:text)).to eq([links.last.text])
      expect(page.at_css("button[popovertarget=new-model-server]")).to be_present
      expect(page.at_css("button[popovertarget=new-openrouter-server]").text.strip).to eq("Add OpenRouter")
      expect(page.at_css("button[popovertarget=new-claude-server]").text.strip).to eq("Add Claude")
    end

    it "counts an OpenRouter server's configured models" do
      openrouter = ModelServer.new(name: "OpenRouter", base_url: "https://openrouter.ai/api/v1", kind: "openrouter").tap { |s| s.save!(validate: false) }
      openrouter.llm_models.create!(model_id: "a/b", enabled: true)
      openrouter.llm_models.create!(model_id: "a/b", enabled: true, providers: %w[deepinfra])
      page = render_inline(ModelServerListComponent.new(servers: [openrouter], current: nil))
      expect(page.at_css("ul.menu a").css("span").map(&:text)).to eq(["OpenRouter", "OpenRouter", "2"])
    end

    it "says there are none yet" do
      page = render_inline(ModelServerListComponent.new(servers: ModelServer.none, current: nil))
      expect(page.text).to include("None yet")
      expect(page.css("ul")).to be_empty
    end
  end

  describe "Claude" do
    let(:account) { {"loggedIn" => true, "subscriptionType" => "pro", "email" => "me@example.com", "orgName" => "Example", "loginExpiresAt" => 3.days.ago.iso8601} }
    let(:claude) do
      ModelServer.new(name: "Claude", kind: "claude", config_dir: "/home/me/.config/claude-personal", account: account)
        .tap { |server| server.save!(validate: false) }
    end

    it "asks for a name and claude's config directory, to add a server or edit one" do
      page = render_inline(ClaudeServerFormComponent.new(server: ModelServer.new(kind: "claude")))
      expect(page.at_css("button[popovertarget=new-claude-server]").text.strip).to eq("Add Claude")
      form = page.at_css("[popover]#new-claude-server form[action='/models/servers']")
      expect(form.at_css("input[type=hidden][name='model_server[kind]']")["value"]).to eq("claude")
      expect(form.at_css("input[name='model_server[config_dir]']")["placeholder"]).to eq("~/.config/claude-personal")
      expect(form.css("input[type=url], input[type=password]")).to be_empty

      page = render_inline(ClaudeServerFormComponent.new(server: claude))
      form = page.at_css("[popover]#edit-model-server form[action='/models/servers/#{claude.id}']")
      expect(form.at_css("input[name='model_server[config_dir]']")["value"]).to eq("/home/me/.config/claude-personal")
      expect(form.at_css("input[name='model_server[kind]']")).to be_nil
    end

    it "shows the account, warning of a login expired, with the command that signs it in again" do
      page = render_inline(LlmModelListComponent.new(server: claude))

      expect(page.at_css("[title]").text).to include("Claude subscription · /home/me/.config/claude-personal")
      expect(page.at_css("form[action='/models/servers/#{claude.id}/refresh'] button")["title"]).to eq("Ask claude whether it's signed in again")
      expect(page.css("[data-model-list-target=filter]")).to be_empty
      expect(page.at_css("dl").text.squish).to include("Plan Pro", "Email me@example.com", "Organization Example", "Login expires 3 days ago")
      expect(page.at_css(".alert-warning").text).to eq("The login has expired.")
      expect(page.at_css(".mockup-code code").text).to eq("CLAUDE_CONFIG_DIR=/home/me/.config/claude-personal claude auth login")
      expect(page.text).to include("on local")
    end

    it "shows the usage limits replies last reported, each window's use and when it resets, warning past 80%" do
      # Mid-morning, so the session's reset is later today, as the text says
      travel_to Time.zone.local(2026, 11, 18, 10)
      claude.update_columns(usage_limits_at: 5.minutes.ago, usage_limits: {
        "status" => "allowed", "window" => "five_hour", "resets_at" => 2.hours.from_now.utc.iso8601,
        "windows" => {
          "seven_day" => {"used" => 0.85, "resets_at" => 3.days.from_now.utc.iso8601, "status" => "allowed_warning"},
          "five_hour" => {"used" => 0.19, "resets_at" => (2.hours + 30.seconds).from_now.utc.iso8601, "status" => "allowed"}
        }
      })
      section = render_inline(ClaudeAccountComponent.new(server: claude)).at_css("#usage_limits_model_server_#{claude.id}")

      expect(section.at_css("h3 + p").text).to eq("As of 5 minutes ago")
      session, week = section.css(".usage-window")
      expect(session.text.squish).to start_with("Session 19% used Resets at ").and end_with(", in about 2 hours")
      expect(session.at_css("progress.progress-primary")["value"]).to eq("19")
      expect(session.at_css(".text-warning")).to be_nil
      expect(week.text.squish).to start_with("Week 85% used Resets on ").and end_with(", in 3 days")
      expect(week.at_css(".text-warning").text).to eq("85% used")
      expect(week.at_css("progress.progress-warning")["value"]).to eq("85")
    end

    it "leaves out the usage limits before any reply has reported them" do
      expect(render_inline(ClaudeAccountComponent.new(server: claude)).at_css("#usage_limits_model_server_#{claude.id}")).to be_nil
    end

    it "says when claude hasn't been asked" do
      claude.update_columns(account: nil)
      page = render_inline(ClaudeAccountComponent.new(server: claude))
      expect(page.at_css(".alert-warning").text.squish).to eq("Claude hasn't been asked yet. Refresh to ask.")
      expect(page.css(".mockup-code")).to be_empty
    end
  end

  describe "OpenRouter" do
    let(:openrouter) do
      ModelServer.new(name: "OpenRouter", base_url: "https://openrouter.ai/api/v1", kind: "openrouter", api_key: "secret", refreshed_at: 1.hour.ago)
        .tap { |server| server.save!(validate: false) }
    end

    before do
      openrouter.catalog_providers.create!(slug: "deepinfra", name: "DeepInfra")
      openrouter.catalog_models.create!(model_id: "deepseek/deepseek-v3.2", name: "DeepSeek V3.2")
      openrouter.catalog_endpoints.create!(model_id: "deepseek/deepseek-v3.2", provider_slug: "deepinfra")
    end

    it "asks only for a key, with the URL filled in" do
      page = render_inline(OpenRouterFormComponent.new(server: ModelServer.new(kind: "openrouter", base_url: ModelServer::OPENROUTER_URL)))
      form = page.at_css("[popover]#new-openrouter-server form[action='/models/servers']")
      expect(form.at_css("input[type=hidden][name='model_server[kind]']")["value"]).to eq("openrouter")
      expect(form.at_css("input[type=password]")).to have_attributes(to_h: include("required" => "required", "value" => ""))
      expect(form.at_css("input[type=url]")["value"]).to eq("https://openrouter.ai/api/v1")
    end

    it "shows the configured models, with their providers, and the catalog to configure more from" do
      openrouter.llm_models.create!(model_id: "deepseek/deepseek-v3.2", name: "DeepSeek V3.2", enabled: true, providers: %w[deepinfra], context_length: 163840, output_price: 0.38)
      openrouter.llm_models.create!(model_id: "deepseek/deepseek-v3.2", name: "DeepSeek V3.2", enabled: true, zero_retention: true, missing: true)
      page = render_inline(LlmModelListComponent.new(server: openrouter))

      rows = page.css("#configured_model_server_#{openrouter.id} li")
      expect(rows.map { |row| row.css(".badge").map(&:text) }).to eq([%w[DeepInfra], %w[any\ provider ZDR missing]])
      expect(rows.first.text.squish).to include("160k", "$0.38/M out")
      expect(rows.first.at_css("form[action='/models/#{rows.first["id"][/\d+/]}'] input[name=_method][value=delete]")).to be_present
      catalog = page.at_css("[data-controller=openrouter-catalog]")
      expect(catalog["data-openrouter-catalog-url-value"]).to eq("/models/servers/#{openrouter.id}/catalog")
      expect(catalog.at_css("form[action='/models/servers/#{openrouter.id}/models'] button[type=submit]").text).to eq("Add")
      expect(page.text.squish).to include("1 model from 1 provider, fetched about 1 hour ago")
      expect(page.css("[data-model-list-target=filter]")).to be_empty
      expect(page.to_html).not_to include("secret")
    end

    it "shows a catalog being fetched, or cut short" do
      openrouter.update_columns(catalog_progress: "25 of 469 models' providers", updated_at: Time.current)
      expect(render_inline(LlmModelListComponent.new(server: openrouter)).text.squish).to include("Fetching the catalog: 25 of 469 models' providers…")
      openrouter.update_columns(updated_at: 1.hour.ago)
      expect(render_inline(LlmModelListComponent.new(server: openrouter)).text.squish).to include("cut short")
    end
  end
end
