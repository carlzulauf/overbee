require "rails_helper"
require "support/sign_in_helpers"

RSpec.describe "the rbbot CLI's API", type: :request do
  define_negated_matcher :not_change, :change

  include ActiveJob::TestHelper

  let(:tproj) { [TprojProject.new("key" => "app", "abbr" => "ap", "session" => "ap", "dir" => "/src/app", "exists" => true)] }
  let(:server) { ModelServer.new(name: "frix", base_url: "http://frix:11434/v1", kind: "ollama").tap { it.save!(validate: false) } }
  let!(:model) { server.llm_models.create!(model_id: "qwen3.6:35b", enabled: true, context_length: 262144) }
  let(:here) { {hostname: Socket.gethostname, directory: "/src/app/lib/rbbot"} }

  before do
    allow_any_instance_of(Tmux).to receive(:sessions) { [] }
    allow_any_instance_of(Host).to receive(:tproj_projects) { tproj }
  end

  def json = JSON.parse(response.body)

  def api(method, path, params = {}, headers: bearer, **more)
    public_send(method, "/api#{path}", params: params.merge(more), headers: headers, as: ((method == :get) ? nil : :json))
  end

  it "says its version, signed out, and turns a CLI too old away" do
    get "/api"
    expect(json).to eq("name" => "overbee", "api" => 1, "min_cli" => "0.1.0", "sign_in" => true)
    get "/api/models", headers: bearer.merge("X-Rbbot-Version" => "0.0.1")
    expect(response).to have_http_status(:upgrade_required)
    expect(json["error"]).to include("too old")
  end

  it "needs a token, which logging out revokes" do
    api(:get, "/models", headers: {})
    expect(response).to have_http_status(:unauthorized)
    expect(json["error"]).to eq("Not signed in. Run rbbot --login.")
    api(:get, "/models")
    expect(response).to have_http_status(:ok)
    api(:delete, "/token")
    expect(response).to have_http_status(:no_content)
    api(:get, "/models")
    expect(response).to have_http_status(:unauthorized)
  end

  it "has a chat's REPL, as a WebSocket, for /pry, signed in" do
    project = hosts(:local).projects.create!(key: "app", directory: "/src/app")
    chat = project.chats.create!(llm_model: model, slug: "counting")
    api(:get, "/chats/counting/repl", headers: {})
    expect(response).to have_http_status(:unauthorized)
    api(:get, "/chats/counting/repl")
    expect(response).to have_http_status(:upgrade_required)
    expect(json["error"]).to eq("This is a WebSocket.")
    api(:get, "/chats/countin/repl")
    expect(response).to have_http_status(:not_found)
    expect(chat.reload).to be_persisted
  end

  it "lists the models that can be picked, the default marked" do
    server.llm_models.create!(model_id: "gemma4:12b", enabled: true, default_model: true)
    server.llm_models.create!(model_id: "off")
    api(:get, "/models")
    expect(json["models"].map { it.values_at("slug", "server", "default") }).to eq([["gemma4-12b", "frix", true], ["qwen3.6-35b", "frix", false]])
    expect(json["models"].last).to include("context_length" => 262144, "auto_compact_at" => 200_000, "name" => "qwen3.6:35b")
  end

  it "finds the project for a directory, or one above it, on the CLI's machine or the one named" do
    api(:get, "/project", here)
    expect(json["project"]).to eq("key" => "app", "directory" => "/src/app", "machine" => "local", "saved" => false)
    api(:get, "/project", here.merge(directory: "/src/elsewhere"))
    expect(json["project"]).to include("key" => "elsewhere", "directory" => "/src/elsewhere")
    api(:get, "/project", here.merge(hostname: "nowhere"))
    expect(response).to have_http_status(:not_found)
    expect(json["error"]).to include("doesn't know this machine (nowhere)", "local and remote")
    api(:get, "/project", here.merge(machine: "REMOTE", directory: "/src/app"))
    expect(json["project"]).to include("machine" => "remote")
  end

  describe "chats" do
    it "starts one in the directory's project on the default model, with its first message, and lists it" do
      expect { api(:post, "/chats", here.merge(content: "Lint the pipelines", auto_run: true)) }.to have_enqueued_job(ChatReplyJob)
      expect(response).to have_http_status(:created)
      chat = json["chat"]
      expect(chat).to include("slug" => "lint-the-pipelines", "title" => "Lint the pipelines", "status" => "generating", "model" => "qwen3.6-35b",
        "auto_run" => true, "effort" => "medium", "project" => {"key" => "app", "directory" => "/src/app", "machine" => "local"})
      expect(chat["messages"].map { it.values_at("role", "content") }).to eq([["user", "Lint the pipelines"]])
      expect(Project.find_by!(key: "app").accessed_at).to be_present

      api(:get, "/chats", here)
      expect(json["chats"].map { it["slug"] }).to eq(["lint-the-pipelines"])
      api(:get, "/chats", here.merge(directory: "/src/elsewhere"))
      expect(json["chats"]).to eq([])
      api(:get, "/chats", all: 1)
      expect(json["chats"].map { it["slug"] }).to eq(["lint-the-pipelines"])

      api(:post, "/chats", here.merge(content: "Then the specs"))
      api(:get, "/chats", here)
      expect(json["chats"].map { it["slug"] }).to eq(["then-the-specs", "lint-the-pipelines"])
      api(:get, "/chats", all: 1, limit: 1)
      expect(json["chats"].map { it["slug"] }).to eq(["then-the-specs"])
    end

    it "starts one on a model by its slug, and says when there's none such" do
      server.llm_models.create!(model_id: "gemma4:12b", enabled: true)
      api(:post, "/chats", here.merge(content: "Hi", model: "gemma4-12b"))
      expect(json.dig("chat", "model")).to eq("gemma4-12b")
      api(:post, "/chats", here.merge(content: "Hi", model: "gpt-9"))
      expect(response).to have_http_status(:not_found)
      expect(json["error"]).to eq("There's no model gpt-9 to pick. rbbot --list-models lists them.")
    end

    context "one already going" do
      let(:project) { hosts(:local).projects.create!(key: "app", directory: "/src/app") }
      let!(:chat) { project.chats.create!(llm_model: model).tap { it.ask!("How many Ruby files?") }.tap { it.update!(status: "idle") } }

      it "is shown whole, with its tool calls and their scripts" do
        reply = chat.messages.create!(role: "assistant", content: "**412**", output_tokens: 10, input_tokens: 900, context_tokens: 910, context_length: 262144)
        call = reply.tool_calls.create!(call_id: "c1", name: "execute_ruby", arguments: {"code" => "puts 412"}, status: "done", result: "412")
        Script.create!(tool: "execute_ruby", status: "ran", source: "puts 412", stdout: "412\n", exit_status: 0, duration: 0.2,
          host_name: "local", directory: "/src/app", chat: chat, tool_call: call)

        api(:get, "/chats/how-many-ruby-files")
        shown = json["chat"]
        expect(shown["messages"].last["tool_calls"].sole).to include("name" => "execute_ruby", "status" => "done",
          "script" => include("source" => "puts 412", "stdout" => "412\n", "exit_status" => 0, "duration" => 0.2))
        expect(shown["last_reply"]).to include("context_tokens" => 910, "text" => "910 / 256k")
      end

      it "finds a chat by a slug it had before, giving its slug now" do
        old_slug = chat.slug
        chat.update!(slug: "renamed")
        api(:get, "/chats/#{old_slug}")
        expect(response).to have_http_status(:ok)
        expect(json["chat"]).to include("slug" => "renamed")
      end

      it "says which chats are nearest a slug that's wrong" do
        api(:get, "/chats/how-many-ruby-filez")
        expect(response).to have_http_status(:not_found)
        expect(json["error"]).to eq("There's no chat how-many-ruby-filez. Did you mean how-many-ruby-files? rbbot --list --all lists them.")
      end

      it "takes my next message, queues one while the model works, but none in an archived chat" do
        expect { api(:post, "/chats/#{chat.slug}/messages", content: "And then?") }.to have_enqueued_job(ChatReplyJob)
        expect(json["message"]).to include("role" => "user", "content" => "And then?")

        expect { api(:post, "/chats/#{chat.slug}/messages", content: "Again?") }
          .to not_change(Message, :count)
          .and have_broadcasted_to(chat).from_channel(ChatChannel).with(a_hash_including("type" => "queued"))
        expect(response).to have_http_status(:accepted)
        queued = chat.queued_messages.reload.sole
        expect(json).to include("queued_message" => include("id" => queued.id, "content" => "Again?"), "chat" => include("status" => "generating"))
        api(:get, "/chats/#{chat.slug}")
        expect(json["chat"]["queued"]).to eq([{"id" => queued.id, "content" => "Again?", "created_at" => queued.created_at.iso8601}])

        api(:delete, "/chats/#{chat.slug}/queued_messages/#{queued.id}")
        expect(json["queued_message"]).to include("content" => "Again?")
        expect(chat.queued_messages.reload).to be_empty
        api(:delete, "/chats/#{chat.slug}/queued_messages/#{queued.id}")
        expect(response).to have_http_status(:not_found)
        expect(json["error"]).to eq("That message has been sent already, or cancelled.")

        chat.update!(status: "idle", archived_at: Time.current)
        api(:post, "/chats/#{chat.slug}/messages", content: "Again?")
        expect(json["error"]).to eq("This chat is archived.")
      end

      it "adds a draft's message to it, unsent, and says it's a draft" do
        draft = project.chats.create!(llm_model: model, draft: true)
        draft.add_to_draft!("Lint the pipelines")
        expect { api(:post, "/chats/#{draft.slug}/messages", content: "Then fix it") }.not_to have_enqueued_job(ChatReplyJob)
        expect(response).to have_http_status(:accepted)
        expect(json).to include("queued_message" => include("content" => "Then fix it"), "chat" => include("draft" => true, "status" => "idle"))
        expect(draft.messages).to be_empty

        api(:post, "/chats/#{draft.slug}/messages", content: "/compact")
        expect(response).to have_http_status(:conflict)
        expect(draft.queued_messages.count).to eq(2)
      end

      it "compacts it for /compact, with the summary left out, but not while the model works" do
        expect { api(:post, "/chats/#{chat.slug}/messages", content: "/compact keep the counts") }.to have_enqueued_job(ChatReplyJob)
        expect(response).to have_http_status(:created)
        expect(json["message"]).to include("role" => "compaction", "content" => "", "instructions" => "keep the counts", "compacting" => true)
        compaction = chat.messages.last
        compaction.update!(content: "We counted the Ruby files")
        chat.reload.compacted!(compaction)

        api(:get, "/chats/#{chat.slug}")
        shown = json["chat"]["messages"]
        expect(shown.map { it.values_at("role", "compacted") }).to eq([["user", true], ["compaction", false]])
        expect(shown.last).to include("content" => "", "compacting" => false)

        chat.update!(status: "generating")
        expect { api(:post, "/chats/#{chat.slug}/messages", content: "/compact") }.not_to change(QueuedMessage, :count)
        expect(response).to have_http_status(:conflict)
        expect(json["error"]).to eq("Wait until the model's done to compact the chat.")

        api(:post, "/chats", here.merge(content: "/compact"))
        expect(json["error"]).to eq("There's nothing to compact yet.")
      end

      it "switches its auto-compaction, and says when it compacts, and why it did" do
        expect(ChatPayload.chat(chat)).to include(auto_compact: true, auto_compact_at: 200_000)
        api(:patch, "/chats/#{chat.slug}", auto_compact: false)
        expect(json["chat"]).to include("auto_compact" => false, "auto_compact_at" => 200_000)
        expect(chat.reload.auto_compact).to be(false)

        compaction = chat.compact!(trigger: "mid_reply")
        expect(ChatPayload.message(compaction)).to include(trigger: "mid_reply", trigger_tokens: be_positive)
      end

      it "changes its model, effort and Auto, unarchives it, and stops it" do
        other = server.llm_models.create!(model_id: "gemma4:12b", enabled: true)
        chat.archive!
        api(:patch, "/chats/#{chat.slug}", model: "gemma4-12b", effort: "high", auto_run: true, archived: false)
        expect(chat.reload).to have_attributes(llm_model: other, effort: "high", auto_run: true, archived?: false)
        api(:patch, "/chats/#{chat.slug}", effort: "loud")
        expect(response).to have_http_status(:unprocessable_content)

        chat.update!(status: "generating")
        api(:post, "/chats/#{chat.slug}/stop")
        expect(json.dig("chat", "status")).to eq("interrupted")
      end

      it "attaches a file to the chat's project, typed by its bytes, with the line for my message" do
        png = "\x89PNG\r\n\x1A\n\x00\x00\x00\rIHDR".b + [10, 10].pack("NN") + "\x08\x02\x00\x00\x00".b
        file = Rack::Test::UploadedFile.new(StringIO.new(png), "application/octet-stream", original_filename: "shot.png")
        post "/api/chats/#{chat.slug}/attachments", params: {file:}, headers: bearer
        expect(response).to have_http_status(:created)
        upload = project.uploads.sole
        expect(json["attachment"]).to eq("id" => upload.id, "filename" => "shot.png", "content_type" => "image/png", "byte_size" => 29,
          "line" => "[Attached: shot.png (image/png, 29 Bytes), attachment:#{upload.id}]")
        expect(upload.download).to eq(png)

        post "/api/chats/#{chat.slug}/attachments", params: {file: "not a file"}, headers: bearer
        expect(response).to have_http_status(:bad_request)
      end

      it "attaches a file before there's a chat, to the directory's project, saving it" do
        file = Rack::Test::UploadedFile.new(StringIO.new("hi\n"), "text/plain", original_filename: "notes.txt")
        post "/api/project/attachments", params: {file:, hostname: Socket.gethostname, directory: "/src/elsewhere"}, headers: bearer
        expect(response).to have_http_status(:created)
        expect(hosts(:local).projects.find_by!(directory: "/src/elsewhere").uploads.sole.filename.to_s).to eq("notes.txt")
      end

      it "runs or rejects a tool call waiting on me, once" do
        chat.update!(status: "waiting")
        call = chat.messages.create!(role: "assistant").tool_calls.create!(call_id: "c1", name: "execute_ruby", arguments: {code: "puts 1"}, status: "waiting", question: "Run this script?")
        api(:post, "/chats/#{chat.slug}/tool_calls/#{call.id}/reject", reason: "Not that")
        expect(call.reload).to have_attributes(decision: "reject", reason: "Not that")
        api(:post, "/chats/#{chat.slug}/tool_calls/#{call.id}/approve")
        expect(response).to have_http_status(:conflict)
        expect(json["error"]).to eq("That's been answered already.")
      end
    end
  end

  describe "the system prompt" do
    let(:environment) do
      {"hostname" => "local", "os" => "Linux", "kernel" => "6.1", "ruby" => "ruby 4", "user" => "carl", "home" => "/home/carl",
       "directory" => "/src/app", "time" => "now", "skills" => {}}
    end

    it "is a new chat's in the directory's project, probed then, measured against the default model" do
      allow(Rbbot::Probe).to receive(:run).and_return(environment)
      api(:get, "/system_prompt", here)
      expect(json).to include("project" => include("key" => "app"), "chat" => nil, "model" => "qwen3.6-35b", "context_length" => 262144)
      expect(json["instructions"]).to include("- Working directory: /src/app")
      expect(json["pieces"].map { it["name"] }).to include("instructions", "environment", "tool execute_ruby")
      expect(json["tools"].map { it["name"] }).to include("execute_ruby")
    end

    it "is a chat's, from its saved environment, with its first reply's measured prompt" do
      chat = hosts(:local).projects.create!(key: "app", directory: "/src/app").chats.create!(llm_model: model, title: "Lint it", environment: environment.merge("time" => "then"))
      chat.messages.create!(role: "assistant", input_tokens: 2345, output_tokens: 3)
      expect(Rbbot::Probe).not_to receive(:run)
      api(:get, "/system_prompt", chat: "lint-it")
      expect(json).to include("chat" => "lint-it", "first_reply_input_tokens" => 2345)
      expect(json["instructions"]).to include("- Time: then")
    end

    it "says when the model's unknown" do
      api(:get, "/system_prompt", here.merge(model: "gpt-9"))
      expect(response).to have_http_status(:not_found)
      expect(json["error"]).to include("rbbot --list-models")
    end
  end
end
