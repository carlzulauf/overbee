require "rails_helper"
require "support/sign_in_helpers"
require "support/mcp_test_server"

RSpec.describe "the Connectors page, and a chat's connectors", type: :request do
  include ActiveJob::TestHelper
  include McpTestServer

  let(:url) { "https://mcp.example.test/mcp" }

  def page = Nokogiri::HTML(response.body)

  it "needs a sign in" do
    get "/connectors"
    expect(response).to redirect_to(sign_in_url)
  end

  context "signed in" do
    before { sign_in }

    it "is linked from the account menu" do
      get "/"
      expect(page.at_css("#account-menu a[href='/connectors']").text).to eq("Connectors")
    end

    it "offers to add one when there are none" do
      get "/connectors"
      expect(page.text).to include("None yet")
      expect(page.at_css("[popover]#new_connector_form form[action='/connectors']")).to be_present
    end

    it "adds one, listing its tools all off, and shows them" do
      stub_mcp_server(url)
      post "/connectors", params: {connector: {name: "Test", url:, auth: "none"}}
      connector = Connector.find_by!(name: "Test")

      expect(response).to redirect_to("/connectors/#{connector.id}")
      follow_redirect!
      expect(page.text).to include("Added Test, with 4 tools, all off")
      expect(page.at_css("a[aria-current=page]").text.squish).to eq("Test connected 0 / 4")
      rows = page.css("##{ActionView::RecordIdentifier.dom_id(connector, :tools)} li.list-row")
      expect(rows.map { it.at_css(".font-mono").text }).to eq(%w[echo write_thing fails structured])
      expect(rows.first.css("input[type=radio]").map { [it["value"], it["checked"]] }).to eq([["off", "checked"], ["ask", nil], ["allow", nil]])
    end

    it "adds one that needs signing in, to sign in from its page" do
      allow_any_instance_of(Connector).to receive(:refresh) { |connector| connector.update!(status: "needs_sign_in") && false }
      post "/connectors", params: {connector: {name: "N2", url:}}
      follow_redirect!
      expect(page.text).to include("Added N2. Sign in to list its tools.", "Not signed in.")
      expect(page.at_css("form[action$='/sign_in'] button").text).to eq("Sign in")
      expect(page.at_css("form[action$='/finish_sign_in'] input[name=callback_url]")).to be_present
    end

    it "doesn't add one without a URL" do
      post "/connectors", params: {connector: {name: "Test", url: ""}}
      expect(response).to have_http_status(:unprocessable_content)
      expect(page.text).to include("Couldn't add Test: Url can't be blank")
    end

    describe "a connector" do
      let!(:connector) do
        Connector.create!(name: "Test", url:, auth: "none", status: "connected", tools: [
          {"name" => "read", "annotations" => {"readOnlyHint" => true}}, {"name" => "write"}
        ])
      end

      it "saves a tool's policy" do
        patch "/connectors/#{connector.id}/policies", params: {policies: {"write" => "ask"}}, as: :turbo_stream
        expect(response.media_type).to eq("text/vnd.turbo-stream.html")
        expect(connector.reload.tool_policies).to eq("write" => "ask")
      end

      it "sets every read-only tool's at once" do
        patch "/connectors/#{connector.id}/policies", params: {reads: "allow"}
        expect(response).to redirect_to("/connectors/#{connector.id}")
        expect(connector.reload.tool_policies).to eq("read" => "allow")
      end

      it "keeps its header value when it's left blank" do
        connector.update!(auth: "header", header_value: "Bearer one")
        patch "/connectors/#{connector.id}", params: {connector: {name: "Renamed", header_value: ""}}
        expect(connector.reload.slice(:name, :header_value)).to eq("name" => "Renamed", "header_value" => "Bearer one")
        get "/connectors/#{connector.id}"
        expect(response.body).not_to include("Bearer one")
      end

      it "sends the browser to sign in, and finishes from the pasted address" do
        connector.update!(auth: "oauth")
        allow_any_instance_of(Connector).to receive(:sign_in_url).and_return("https://auth.example.test/authorize?state=s")
        post "/connectors/#{connector.id}/sign_in"
        expect(response).to redirect_to("https://auth.example.test/authorize?state=s")

        allow_any_instance_of(Connector).to receive(:finish_sign_in!).with("http://127.0.0.1:53682/mcp/oauth/callback?code=c&state=s").and_return(true)
        post "/connectors/#{connector.id}/finish_sign_in", params: {callback_url: "http://127.0.0.1:53682/mcp/oauth/callback?code=c&state=s"}
        follow_redirect!
        expect(page.text).to include("Signed in to Test")
      end

      it "says why signing in failed" do
        connector.update!(auth: "oauth")
        post "/connectors/#{connector.id}/finish_sign_in", params: {callback_url: "nope"}
        follow_redirect!
        expect(page.text).to include("That address has no code or error in it")
      end

      it "deletes it" do
        delete "/connectors/#{connector.id}"
        expect(response).to redirect_to("/connectors")
        expect(Connector.count).to eq(0)
      end
    end

    describe "in chats" do
      let(:tproj) { [TprojProject.new("key" => "app", "abbr" => "ap", "session" => "ap", "dir" => "/src/app", "exists" => true)] }
      let(:server) { ModelServer.new(name: "frix", base_url: "http://frix:11434/v1", kind: "ollama").tap { it.save!(validate: false) } }
      let!(:model) { server.llm_models.create!(model_id: "qwen3:30b", enabled: true) }
      let!(:project) { hosts(:local).projects.create!(key: "app", directory: "/src/app") }
      let!(:n2) { Connector.create!(name: "N2", url:, status: "connected") }
      let!(:monday) { Connector.create!(name: "monday", url: "https://mcp.monday.test/mcp", status: "connected") }
      let(:base) { "/hosts/local/projects/app" }

      before do
        allow_any_instance_of(Tmux).to receive(:sessions) { [] }
        allow_any_instance_of(Host).to receive(:tproj_projects) { tproj }
      end

      it "starts a new chat with the connectors checked, which the project's next new chat starts with" do
        get "#{base}/chats/new"
        expect(page.css("input[name='connector_ids[]'][type=checkbox]").map { [it["value"], it["checked"]] }).to eq([[monday.id.to_s, nil], [n2.id.to_s, nil]])

        perform_enqueued_jobs(only: []) { post "#{base}/chats", params: {content: "Hi", llm_model_id: model.id, connector_ids: ["", n2.id.to_s, "999"]} }
        chat = project.chats.last
        expect(chat.connector_ids).to eq([n2.id])
        expect(chat.connectors).to eq([n2])
        expect(project.reload.connector_ids).to eq([n2.id])

        get "#{base}/chats/new"
        expect(page.css("input[name='connector_ids[]'][checked]").map { it["value"] }).to eq([n2.id.to_s])
        expect(project.chats.create!(llm_model: model).connector_ids).to eq([n2.id])
      end

      it "changes a chat's from its menu" do
        chat = project.chats.create!(llm_model: model)
        get "#{base}/chats/#{chat.id}"
        expect(page.css("form#settings_chat_#{chat.id} input[name='chat[connector_ids][]']").map { it["value"] }).to eq(["", monday.id.to_s, n2.id.to_s])

        patch "#{base}/chats/#{chat.id}", params: {chat: {connector_ids: ["", monday.id.to_s]}}
        expect(chat.reload.connector_ids).to eq([monday.id])
        patch "#{base}/chats/#{chat.id}", params: {chat: {connector_ids: [""]}}
        expect(chat.reload.connector_ids).to eq([])
      end

      it "shows no menu before a connector's been added" do
        Connector.delete_all
        get "#{base}/chats/new"
        expect(page.css("input[name='connector_ids[]']")).to be_empty
      end
    end
  end
end
