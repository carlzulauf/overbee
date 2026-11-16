require "rails_helper"
require "support/model_server_stubs"

RSpec.describe "the Models page", type: :request do
  def sign_in
    auth = OmniAuth::AuthHash.new(
      provider: "underbee", uid: "user-1",
      credentials: { token: "access", refresh_token: "refresh", expires_in: 3600 },
      extra: { raw_info: { "name" => "Carl", "email" => "carl@example.com", "role" => "admin" } },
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
    stub_ollama(models: %w(qwen3:30b gemma4:12b), loaded: { "qwen3:30b" => 32768 })
    post "/models/servers", params: { model_server: { name: "frix", base_url: "http://frix:11434", kind: "", api_key: "" } }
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
    expect(rows.map { |row| row.at_css(".font-medium").text }).to eq(%w(gemma4:12b qwen3:30b))
    expect(rows.map { |row| row.at_css("input[type=checkbox]")["checked"] }).to eq([nil, nil])
    expect(rows.map { |row| row.at_css("button[popovertarget]").text.squish }).to eq(["max 256k", "32k"])
  end

  it "shows the first server at /models" do
    server = add_frix
    get "/models"
    expect(page.at_css("#model-server-name").text).to eq(server.name)
  end

  it "doesn't save a server that can't be reached, and the form says why" do
    stub_request(:get, %r{frix:11434}).to_raise(Errno::ECONNREFUSED)
    post "/models/servers", params: { model_server: { name: "frix", base_url: "http://frix:11434/v1", kind: "ollama" } }

    expect(response).to have_http_status(:unprocessable_content)
    expect(ModelServer.count).to eq(0)
    form = page.at_css("[popover]#new-model-server[data-controller=show-popover]")
    expect(form.at_css("[role=alert]").text).to eq("Couldn't reach frix: connection refused")
    expect(form.at_css("input[name='model_server[base_url]']")["value"]).to eq("http://frix:11434/v1")
  end

  it "enables a model, sending back its row and the server's counts" do
    server = add_frix
    model = server.llm_models.find_by!(model_id: "qwen3:30b")

    patch "/models/#{model.id}", params: { llm_model: { enabled: "1" } }, as: :turbo_stream
    expect(model.reload).to be_enabled
    streams = page.css("turbo-stream")
    expect(streams.map { |stream| [stream["action"], stream["target"]] }).to eq([
      ["replace", "llm_model_#{model.id}"], ["replace", "item_model_server_#{server.id}"], ["update", "model-alerts"],
    ])
    expect(streams[1].text.squish).to include("1 / 2")
    expect(LlmModel.pickable).to eq([model])

    patch "/models/#{model.id}", params: { llm_model: { enabled: "0" } }
    expect(response).to redirect_to("/models/servers/#{server.id}")
    expect(model.reload).not_to be_enabled
  end

  it "sets a model's context length by hand, and clears it" do
    model = add_frix.llm_models.find_by!(model_id: "gemma4:12b")

    patch "/models/#{model.id}", params: { llm_model: { context_length_override: "65536" } }, as: :turbo_stream
    expect(model.reload.effective_context_length).to eq(65536)
    expect(page.at_css("turbo-stream[target=llm_model_#{model.id}] button[popovertarget]").text.squish).to eq("64k*")

    patch "/models/#{model.id}", params: { llm_model: { context_length_override: "-1" } }, as: :turbo_stream
    expect(page.at_css("turbo-stream[target=model-alerts] [role=alert]").text).to include("must be greater than 0")
    expect(model.reload.context_length_override).to eq(65536)

    patch "/models/#{model.id}", params: { llm_model: { context_length_override: "" } }, as: :turbo_stream
    expect(model.reload.context_length_override).to be_nil
  end

  it "refreshes a server's models" do
    server = add_frix
    stub_ollama(models: %w(qwen3:30b llama3:8b))

    post "/models/servers/#{server.id}/refresh"
    follow_redirect!
    expect(page.text).to include("Refreshed frix")
    expect(server.llm_models.reload.map { |model| [model.model_id, model.missing?] }).to eq(
      [["llama3:8b", false], ["qwen3:30b", false], ["gemma4:12b", true]],
    )
    expect(page.css(".badge-warning").map(&:text)).to eq(%w(missing))
  end

  it "says why a refresh failed" do
    server = add_frix
    stub_request(:get, "http://frix:11434/v1/models").to_timeout
    post "/models/servers/#{server.id}/refresh"
    follow_redirect!
    expect(page.at_css("[role=alert]").text).to include("Couldn't refresh frix: frix didn't answer in time")
  end

  it "edits a server, keeping its key when the field is left blank, and never showing it" do
    stub_openai("https://dwarf.example/v1", key: "secret", models: [{ id: "deepseek-v4" }])
    post "/models/servers", params: { model_server: { name: "DwarfStar", base_url: "https://dwarf.example/v1", kind: "", api_key: "secret" } }
    server = ModelServer.find_by!(name: "DwarfStar")
    expect(server.kind).to eq("openai")

    patch "/models/servers/#{server.id}", params: { model_server: { name: "Dwarf", base_url: "https://dwarf.example/v1", kind: "openai", api_key: "" } }
    expect(server.reload).to have_attributes(name: "Dwarf", api_key: "secret")
    follow_redirect!
    expect(response.body).not_to include("secret")
    expect(page.at_css("#edit-model-server input[name='model_server[api_key]']")["placeholder"]).to eq("Unchanged")

    stub_openai("https://dwarf.example/v1", models: [{ id: "deepseek-v4" }])
    patch "/models/servers/#{server.id}", params: { model_server: { name: "Dwarf", base_url: "https://dwarf.example/v1", kind: "openai", api_key: "", clear_api_key: "1" } }
    expect(server.reload.api_key).to be_nil
  end

  it "doesn't save a new key the server rejects" do
    stub_openai("https://dwarf.example/v1", models: [{ id: "deepseek-v4" }])
    post "/models/servers", params: { model_server: { name: "DwarfStar", base_url: "https://dwarf.example/v1", kind: "openai" } }
    server = ModelServer.find_by!(name: "DwarfStar")
    stub_request(:get, "https://dwarf.example/v1/models").to_return(status: 401)

    patch "/models/servers/#{server.id}", params: { model_server: { name: "DwarfStar", base_url: "https://dwarf.example/v1", kind: "openai", api_key: "wrong" } }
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
    patch "/models/999", params: { llm_model: { enabled: "1" } }
    expect(response).to have_http_status(:not_found)
  end
end
