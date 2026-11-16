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
      expect(row["data-search"]).to eq("qwen3:30b")
      toggle = row.at_css("form[action='/models/#{model.id}'] input[type=checkbox].toggle")
      expect(toggle["checked"]).to eq("checked")
      expect(toggle["data-action"]).to eq("model-list#submit")
      expect(row.at_css("button[popovertarget=context_llm_model_#{model.id}]").text.squish).to eq("32k")
      form = row.at_css("[popover]#context_llm_model_#{model.id} form")
      expect(form.at_css("input[name='llm_model[context_length_override]']")["placeholder"]).to eq("32768")
      expect(form.text).to include("Blank uses the server's, 32,768")
    end

    it "marks a length set by hand, the model's maximum when that's all that's known, and nothing known" do
      [
        [{ context_length: 32768, context_length_override: 65536 }, "64k*"],
        [{ max_context_length: 262144 }, "max 256k"],
        [{}, "—"],
      ].each_with_index do |(attributes, label), index|
        model = server.llm_models.create!(model_id: "m#{index}", **attributes)
        expect(render_inline(LlmModelRowComponent.new(model: model)).at_css("button[popovertarget]").text.squish).to eq(label)
      end
    end

    it "shows a display name over the id, and badges a missing model and one without tools" do
      model = server.llm_models.create!(model_id: "openai/gpt-5", name: "OpenAI: GPT-5", missing: true, supports_tools: false)
      page = render_inline(LlmModelRowComponent.new(model: model))

      expect(page.at_css(".font-medium").text).to eq("OpenAI: GPT-5")
      expect(page.css(".badge").map(&:text)).to eq(["missing", "no tools"])
      expect(page.at_css("li")["data-search"]).to eq("openai/gpt-5 openai: gpt-5")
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
      expect(page.css("li.list-row .font-medium").map(&:text)).to eq(%w(a b))
      expect(page.at_css("[popover]#edit-model-server:not([data-controller])")).to be_present
    end

    it "says when the server has no models" do
      expect(render_inline(LlmModelListComponent.new(server: server)).text).to include("The server lists no models.")
    end
  end

  describe ModelServerFormComponent do
    it "adds a server, its kind detected unless chosen" do
      page = render_inline(ModelServerFormComponent.new(server: ModelServer.new))

      expect(page.at_css("button[popovertarget=new-model-server]").text).to eq("Add server")
      form = page.at_css("[popover]#new-model-server form[action='/models/servers']")
      expect(form.css("select option").map(&:text)).to eq(["Detect", "Ollama", "OpenAI-compatible", "OpenRouter"])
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
    end

    it "says there are none yet" do
      page = render_inline(ModelServerListComponent.new(servers: ModelServer.none, current: nil))
      expect(page.text).to include("None yet")
      expect(page.css("ul")).to be_empty
    end
  end
end
