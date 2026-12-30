require "rails_helper"

RSpec.describe "rbbot's chats", type: :request do
  include ActiveJob::TestHelper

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

  let(:tproj) { [TprojProject.new("key" => "app", "abbr" => "ap", "session" => "ap", "dir" => "/src/app", "exists" => true)] }
  let(:server) { ModelServer.new(name: "frix", base_url: "http://frix:11434/v1", kind: "ollama").tap { |server| server.save!(validate: false) } }
  let!(:model) { server.llm_models.create!(model_id: "qwen3:30b", enabled: true) }
  let!(:project) { hosts(:local).projects.create!(key: "app", directory: "/src/app") }
  let(:chat) { project.chats.create!(llm_model: model) }
  let(:base) { "/hosts/local/projects/app" }
  let(:rbbot) { "#{base}/chats/new" }

  before do
    allow_any_instance_of(Tmux).to receive(:sessions) { [] }
    allow_any_instance_of(Host).to receive(:tproj_projects) { tproj }
  end

  def page = Nokogiri::HTML(response.body)

  it "needs a sign in" do
    post "#{base}/chats", params: {content: "Hi"}
    expect(response).to redirect_to(sign_in_url)
    post "#{base}/chats/#{chat.id}/messages", params: {content: "Hi"}
    expect(response).to redirect_to(sign_in_url)
  end

  context "signed in" do
    before { sign_in }

    it "shows an agent whose it is, linking to the call that started it, and nests it under its parent in the sidebar" do
      parent = project.chats.create!(llm_model: model, title: "Migrate billing")
      call = parent.messages.create!(role: "assistant").tool_calls.create!(call_id: "c1", name: "spawn_agent", arguments: {"task" => "Audit"}, status: "done")
      agent = project.chats.create!(llm_model: model, parent:, title: "Route audit", spawned_by_tool_call_id: call.id)

      get "#{base}/chats/#{agent.id}"
      link = page.at_css(".chat-parent a")
      expect(link.text).to eq("Migrate billing")
      expect(link["href"]).to eq("#{base}/chats/#{parent.id}#tool_call_#{call.id}")
      expect(page.css("##{ChatItemComponent.target(parent)} ul[data-agents] > li").map { it["id"] }).to eq([ChatItemComponent.target(agent)])
    end

    describe "the ⋮ menu's title and slug" do
      let(:chat) { project.chats.create!(llm_model: model).tap { it.ask!("Lint the pipelines") }.reload }
      let(:chat_path) { "#{base}/chats/#{chat.id}" }

      it "shows them, each with Regenerate, and marks the custom ones" do
        get chat_path
        names = page.at_css("#names_chat_#{chat.id}")
        expect(names.at_css("form[action='#{chat_path}/title'] input[name=title]")["value"]).to eq("Lint the pipelines")
        expect(names.at_css("form[action='#{chat_path}/slug'] input[name=slug]")["value"]).to eq("lint-the-pipelines")
        expect(names.css("button[form=chat-retitle]:not([disabled])").size).to eq(2)
        expect(page.at_css("form#chat-retitle")["action"]).to eq("#{chat_path}/retitle")
        expect(names.text).not_to include("custom")

        chat.update!(title_custom: true, slug_custom: true)
        get chat_path
        expect(page.css("#names_chat_#{chat.id} .badge").map(&:text)).to eq(%w[custom custom])
        expect(page.css("button[form=chat-retitle][disabled]").size).to eq(2)
      end

      it "saves a title by hand, custom from then on, and its slug with it" do
        patch "#{chat_path}/title", params: {title: "Pipelines, linted"}
        expect(response).to redirect_to(chat_path)
        expect(chat.reload).to have_attributes(title: "Pipelines, linted", title_custom: true, slug: "pipelines-linted", slug_custom: false)
      end

      it "saves a slug by hand, or makes it from the title again when it's blank" do
        patch "#{chat_path}/slug", params: {slug: "My Lint"}
        expect(chat.reload).to have_attributes(slug: "my-lint", slug_custom: true)
        patch "#{chat_path}/slug", params: {slug: ""}
        expect(chat.reload).to have_attributes(slug: "lint-the-pipelines", slug_custom: false)
      end

      it "writes both again in a job, saying with what" do
        expect { post "#{chat_path}/retitle" }.to have_enqueued_job(ChatTitleJob).with(chat.id)
        follow_redirect!
        expect(page.text).to include("No summarizer is picked")
        server.llm_models.create!(model_id: "gemma4:12b", summarizer_model: true)
        post "#{chat_path}/retitle"
        follow_redirect!
        expect(page.text).to include("gemma4:12b is writing a new title")
      end
    end

    it "offers a new chat on the project's page, with the models to pick" do
      get rbbot
      form = page.at_css("form#new_chat")
      expect(form["action"]).to eq("#{base}/chats")
      expect(form.at_css("textarea[name=content]")).to be_present
      expect(page.css("select[form=new_chat] optgroup[label=frix] option").map(&:text)).to eq(["qwen3:30b"])
      expect(page.at_css("input[type=checkbox][name=auto_run][form=new_chat]")).to be_present
      expect(page.at_css("select[name=effort][form=new_chat] option[selected]")["value"]).to eq("medium")
    end

    it "types the message in an editor that shows its Markdown, sending its text in a hidden field" do
      get rbbot
      form = page.at_css("form#new_chat")
      field = form.at_css("textarea[name=content]")
      expect(field.to_h).to include("hidden" => "hidden", "data-composer-target" => "input")
      expect(field["required"]).to be_nil
      editor = form.at_css("[contenteditable=true][role=textbox]")
      expect(editor.to_h).to include("aria-label" => "Message", "data-composer-target" => "editor", "data-placeholder" => "Ask rbbot about #{project.key}…")
      expect(form["data-action"]).to include("submit->composer#submit")
    end

    it "has a paper clip that attaches files to the project, without sending them with the message" do
      get rbbot
      form = page.at_css("form#new_chat")
      expect(form["data-composer-uploads-value"]).to eq("#{base}/uploads")
      picker = form.at_css("label[aria-label='Attach files'] input[type=file][multiple]")
      expect(picker.to_h).to include("data-action" => "change->composer#pick", "form" => "")
      expect(picker["name"]).to be_nil
    end

    it "starts a new chat's message with what it's given, as a pull request's Review button gives it" do
      get rbbot, params: {message: "/n2-good-review https://github.com/acme/app/pull/5"}
      expect(page.at_css("form#new_chat textarea[name=content]").text.strip).to eq("/n2-good-review https://github.com/acme/app/pull/5")
    end

    it "starts a new chat on the default model, or the last chat's, and offers to resume one in a terminal" do
      gemma = server.llm_models.create!(model_id: "gemma4:12b", enabled: true)
      project.chats.create!(llm_model: gemma)
      get rbbot
      expect(page.at_css("select[name=llm_model_id][form=new_chat] option[selected]").text).to eq("gemma4:12b")

      model.update!(default_model: true)
      get rbbot
      expect(page.at_css("select[name=llm_model_id][form=new_chat] option[selected]").text).to eq("qwen3:30b")
      post "#{base}/chats", params: {content: "Lint the pipelines"}
      chat = Chat.last
      expect(chat).to have_attributes(llm_model: model, slug: "lint-the-pipelines")

      get "#{base}/chats/#{chat.id}"
      expect(page.at_css("#chat-menu [data-controller=clipboard] input[readonly]")["value"]).to eq("rbbot --resume lint-the-pipelines")
    end

    it "sends to the Models page when there's no model to pick" do
      model.update!(enabled: false)
      get rbbot
      expect(page.at_css("form#new_chat")).to be_nil
      expect(page.at_css("a[href='/models']")).to be_present
    end

    it "starts a chat with its first message, which counts as an access" do
      expect { post "#{base}/chats", params: {content: "How many Ruby files?", llm_model_id: model.id, auto_run: "1"} }
        .to have_enqueued_job(ChatReplyJob)
      chat = Chat.last
      expect(response).to redirect_to("#{base}/chats/#{chat.id}")
      expect(chat).to have_attributes(project: project, llm_model: model, auto_run: true, title: "How many Ruby files?", status: "generating", effort: "medium")
      expect(chat.messages.sole).to have_attributes(role: "user", content: "How many Ruby files?")
      expect(project.reload.accessed_at).to be_within(1.second).of(Time.current)
    end

    it "starts a chat with the effort picked, or medium for one that can't be" do
      post "#{base}/chats", params: {content: "Think hard", llm_model_id: model.id, effort: "xhigh"}
      expect(Chat.last.effort).to eq("xhigh")
      post "#{base}/chats", params: {content: "Think", llm_model_id: model.id, effort: "extreme"}
      expect(Chat.last.effort).to eq("medium")
    end

    it "won't start an empty chat" do
      expect { post "#{base}/chats", params: {content: " "} }.not_to change(Chat, :count)
      expect(response).to redirect_to(rbbot)
    end

    it "shows a chat, subscribed to its broadcasts, with its messages and the sidebar" do
      chat.messages.create!(role: "user", content: "Hi there")
      chat.messages.create!(role: "assistant", content: "Hello", output_tokens: 10, tokens_per_second: 20, context_tokens: 300, context_length: 32768)
      chat.update!(title: "Hi there")
      get "#{base}/chats/#{chat.id}"

      expect(response).to have_http_status(:ok)
      expect(page.at_css("turbo-cable-stream-source")["signed-stream-name"]).to be_present
      expect(page.css(".message").map { |message| message["data-role"] }).to eq(%w[user assistant])
      expect(page.at_css("#status_chat_#{chat.id}").text).to include("20 tok/s · 300 / 32k")
      expect(page.at_css("#chats .menu-active").text).to include("Hi there")
      expect(page.at_css("form[action='#{base}/chats/#{chat.id}/messages'] textarea")).to be_present
      expect(page.at_css(".chat-stop")["form"]).to eq("stop_chat_#{chat.id}")
      expect(page.at_css("form#stop_chat_#{chat.id}")["action"]).to eq("#{base}/chats/#{chat.id}/stop")
      expect(page.at_css("#chat-menu")).to be_present
    end

    it "renders the model's Markdown, and leaves mine as I typed it" do
      chat.messages.create!(role: "user", content: "**not bold** <b>hi</b>")
      chat.messages.create!(role: "assistant", content: "**bold**\n\n```ruby\nputs 1\n```\n\n<script>alert(1)</script>")
      get "#{base}/chats/#{chat.id}"

      mine, theirs = page.css(".message")
      expect(mine.at_css(".chat-end .chat-bubble").text).to eq("**not bold** <b>hi</b>")
      expect(theirs.at_css(".markdown strong").text).to eq("bold")
      expect(theirs.at_css(".markdown pre.highlight .nb").text).to eq("puts")
      expect(theirs.at_css("script")).to be_nil
    end

    it "hides the token figures until there's a reply with them" do
      get "#{base}/chats/#{chat.id}"
      expect(page.at_css("#status_chat_#{chat.id} .chat-stats")).to be_nil
    end

    it "marks the context past 80% of the model's, with the chat's average rate in the tooltip" do
      chat.messages.create!(role: "assistant", content: "A", output_tokens: 5, tokens_per_second: 10)
      chat.messages.create!(role: "assistant", content: "B", output_tokens: 5, tokens_per_second: 30, context_tokens: 30000, context_length: 32768)
      get "#{base}/chats/#{chat.id}"
      stats = page.at_css("#status_chat_#{chat.id} .chat-stats")
      expect(stats.text).to eq("30 tok/s · 30k / 32k")
      expect(stats["data-tip"]).to eq("Average 20 tok/s over the chat")
      expect(stats.at_css(".text-warning").text).to eq("30k / 32k")
    end

    describe "the sidebar's list" do
      let!(:active) { project.chats.create!(llm_model: model, title: "Tidy the models", last_message_at: 1.hour.ago) }
      let!(:busy) { project.chats.create!(llm_model: model, title: "Count the files", status: "waiting", last_message_at: 1.minute.ago) }
      let!(:archived) { project.chats.create!(llm_model: model, title: "Old news", archived_at: 1.day.ago) }

      def titles = page.css("li[data-chat-id] a").map { |link| link.text.squish }

      it "lists the active chats, most recently active first, marked while busy, with the archive below" do
        get "#{base}/chats"
        expect(page.at_css("turbo-frame#chat_list")).to be_present
        expect(titles).to eq(["Count the files ?", "Tidy the models"])
        expect(page.at_css("a[href='#{base}/chats?archived=1']").text.squish).to eq("Archive 1")

        get rbbot
        expect(page.at_css("#chats turbo-cable-stream-source")).to be_present
        expect(titles).to eq(["Count the files ?", "Tidy the models"])
      end

      it "lists the archived chats, with a way back" do
        get "#{base}/chats", params: {archived: 1}
        expect(titles).to eq(["Old news"])
        expect(page.at_css("a[href='#{base}/chats']")).to be_present
      end

      it "searches the chats' messages and scripts, opening a chat at what matched" do
        message = archived.messages.create!(role: "assistant", content: "The gemfile pins rails")
        call = active.messages.create!(role: "assistant").tool_calls.create!(call_id: "c1", name: "execute_ruby", arguments: {}, status: "done")
        Script.create!(chat: active, tool_call: call, tool: "execute_ruby", source: "puts File.read('Gemfile')", host_name: "local", directory: "/src/app", status: "ran")

        get "#{base}/chats", params: {q: "gemfile"}
        links = page.css("turbo-frame#chat_list li a")
        expect(links.map { |link| link["href"] }).to contain_exactly(
          "#{base}/chats/#{archived.id}?at=message_#{message.id}#message_#{message.id}", "#{base}/chats/#{active.id}?at=tool_call_#{call.id}#tool_call_#{call.id}"
        )
        expect(links.map { |link| link["data-turbo-frame"] }.uniq).to eq(["_top"])
        expect(page.css("mark").map(&:text).map(&:downcase)).to eq(["gemfile", "gemfile"])
      end

      it "finds nothing in another project's chats" do
        hosts(:local).projects.create!(key: "other", directory: "/src/other").chats.create!.messages.create!(role: "user", content: "gemfile")
        get "#{base}/chats", params: {q: "gemfile"}
        expect(page.css("turbo-frame#chat_list li a")).to be_empty
        expect(page.text).to include("Nothing matches")
      end
    end

    it "doesn't show another project's chat" do
      other = hosts(:local).projects.create!(key: "other", directory: "/src/other").chats.create!
      get "#{base}/chats/#{other.id}"
      expect(response).to have_http_status(:not_found)
    end

    it "sends my next message, which counts as an access" do
      project.update!(accessed_at: 1.day.ago)
      expect { post "#{base}/chats/#{chat.id}/messages", params: {content: "And then?"} }.to have_enqueued_job(ChatReplyJob).with(chat.id)
      expect(response).to redirect_to("#{base}/chats/#{chat.id}")
      expect(chat.messages.last.content).to eq("And then?")
      expect(project.reload.accessed_at).to be_within(1.second).of(Time.current)

      # From the page, by Turbo, which hears of it by broadcast
      chat.reload.update!(status: "idle")
      post "#{base}/chats/#{chat.id}/messages", params: {content: "And now?"}, headers: {"Accept" => "text/vnd.turbo-stream.html, text/html"}
      expect(response.media_type).to eq("text/vnd.turbo-stream.html")
      expect(response.body).to be_empty
    end

    it "won't send to an archived chat" do
      chat.update!(status: "idle", archived_at: Time.current)
      expect { post "#{base}/chats/#{chat.id}/messages", params: {content: "Hey"} }.not_to change(Message, :count)
      expect(chat.queued_messages).to be_empty
    end

    it "queues what I send while a reply is generating, below the chat, until I cancel it" do
      chat.update!(status: "generating")
      expect { post "#{base}/chats/#{chat.id}/messages", params: {content: "Then lint it"} }.not_to change(Message, :count)
      expect(ChatReplyJob).not_to have_been_enqueued
      queued = chat.queued_messages.sole
      expect(queued.content).to eq("Then lint it")

      get "#{base}/chats/#{chat.id}"
      bubble = page.at_css("#queued_chat_#{chat.id} #queued_message_#{queued.id}")
      expect(bubble.text).to include("Queued", "Then lint it")
      cancel = bubble.at_css("form")
      expect(cancel["action"]).to eq("#{base}/chats/#{chat.id}/queued_messages/#{queued.id}")
      expect(page.at_css(".chat-send")).to be_present

      delete cancel["action"], headers: {"Accept" => "text/vnd.turbo-stream.html, text/html"}
      expect(response.media_type).to eq("text/vnd.turbo-stream.html")
      expect(chat.queued_messages).to be_empty
      delete cancel["action"]
      expect(response).to redirect_to("#{base}/chats/#{chat.id}")
    end

    describe "drafts" do
      let(:draft) { project.chats.create!(llm_model: model, draft: true) }
      let(:draft_path) { "#{base}/chats/#{draft.id}" }

      it "is offered on the new chat page only, not in a chat that's started" do
        get rbbot
        button = page.at_css("button[name=draft][form=new_chat]")
        expect(button.text).to include("Save draft")
        expect(button.key?("formnovalidate")).to be(true)

        get "#{base}/chats/#{chat.id}"
        expect(page.at_css("button[name=draft]")).to be_nil
        expect(page.at_css(".chat-draft")).to be_nil
        expect(page.text).not_to include("Start Chat")
      end

      it "saves the new chat as a draft, with its message unsent, or with none" do
        expect { post "#{base}/chats", params: {content: "Lint the pipelines", llm_model_id: model.id, effort: "high", draft: "1"} }
          .not_to have_enqueued_job(ChatReplyJob)
        saved = Chat.last
        expect(response).to redirect_to("#{base}/chats/#{saved.id}")
        expect(saved).to have_attributes(draft: true, status: "idle", effort: "high", title: "Lint the pipelines")
        expect(saved.messages).to be_empty
        expect(saved.queued_messages.sole.content).to eq("Lint the pipelines")

        post "#{base}/chats", params: {content: "", draft: "1"}
        expect(Chat.last).to have_attributes(draft: true, title: nil)
        expect(Chat.last.queued_messages).to be_empty
      end

      it "shows its messages, each removable, with Start Chat and Start in New Chat, and is marked in the sidebar" do
        draft.add_to_draft!("Lint the pipelines")
        queued = draft.queued_messages.sole
        get draft_path
        bubble = page.at_css("#queued_chat_#{draft.id} #queued_message_#{queued.id}")
        expect(bubble.text).to include("Draft", "Lint the pipelines")
        expect(bubble.at_css("button")["title"]).to eq("Remove from the draft")
        panel = page.at_css(".chat-draft")
        expect(panel.at_css("form[action='#{draft_path}/start'] button").text).to eq("Start Chat")
        expect(panel.at_css("form[action='#{draft_path}/start_new'] button").text).to eq("Start in New Chat")
        expect(page.at_css(".chat-send")["aria-label"]).to eq("Add to draft")
        expect(page.at_css("#status_chat_#{draft.id}").text).to include("Draft")
        expect(page.at_css("#item_chat_#{draft.id} .badge").text).to eq("Draft")
        expect(page.at_css("button[form=chat-compact]")).to be_nil

        delete "#{draft_path}/queued_messages/#{queued.id}"
        expect(draft.queued_messages.reload).to be_empty
      end

      it "queues what I send to it, without sending it" do
        expect { post "#{draft_path}/messages", params: {content: "Then fix what fails"} }.not_to have_enqueued_job(ChatReplyJob)
        expect(draft.queued_messages.sole.content).to eq("Then fix what fails")
        expect(draft.messages).to be_empty
        post "#{draft_path}/messages", params: {content: "/compact"}
        expect(flash[:alert]).to eq("Start the draft first")
        expect(draft.queued_messages.count).to eq(1)
      end

      it "starts, sending its messages to the model" do
        draft.add_to_draft!("Lint the pipelines")
        expect { post "#{draft_path}/start" }.to have_enqueued_job(ChatReplyJob).with(draft.id)
        expect(response).to redirect_to(draft_path)
        expect(draft.reload).to have_attributes(draft: false, status: "generating")
        expect(draft.messages.sole.content).to eq("Lint the pipelines")

        get draft_path
        expect(page.at_css(".chat-draft")).to be_nil
        expect(page.at_css(".chat-send")["aria-label"]).to eq("Send")
      end

      it "starts a new chat from a copy of its messages, staying a draft" do
        draft.add_to_draft!("Lint the pipelines")
        expect { post "#{draft_path}/start_new" }.to change(Chat, :count).by(1)
        copy = Chat.last
        expect(response).to redirect_to("#{base}/chats/#{copy.id}")
        expect(copy.messages.sole.content).to eq("Lint the pipelines")
        expect(draft.reload).to have_attributes(draft: true, status: "idle")
        expect(draft.queued_messages.sole.content).to eq("Lint the pipelines")
      end

      it "won't start with nothing in it" do
        post "#{draft_path}/start"
        expect(response).to redirect_to(draft_path)
        expect(flash[:alert]).to eq("Add a message to the draft first.")
        expect(draft.reload.draft).to be(true)
        post "#{chat_url = "#{base}/chats/#{chat.id}"}/start"
        expect(flash[:alert]).to eq("This chat isn't a draft.")
        expect(response).to redirect_to(chat_url)
      end
    end

    describe "compacting" do
      before do
        chat.messages.create!(role: "user", content: "Hi")
        chat.messages.create!(role: "assistant", content: "Hello.")
      end

      it "is in the chat's menu, which asks first" do
        get "#{base}/chats/#{chat.id}"
        form = page.at_css("form#chat-compact")
        expect(form["action"]).to eq("#{base}/chats/#{chat.id}/compactions")
        expect(form["data-turbo-confirm"]).to include("summary")
        expect(page.at_css("#chat-menu button[form=chat-compact]").text).to eq("Compact")

        expect { post form["action"], headers: {"Accept" => "text/vnd.turbo-stream.html, text/html"} }.to have_enqueued_job(ChatReplyJob).with(chat.id)
        expect(response.media_type).to eq("text/vnd.turbo-stream.html")
        expect(chat.messages.last).to have_attributes(role: "compaction", instructions: nil)
      end

      it "is what /compact does, with instructions, and is turned away while the model works" do
        post "#{base}/chats/#{chat.id}/messages", params: {content: "/compact the greeting"}
        expect(chat.messages.last).to have_attributes(role: "compaction", instructions: "the greeting")

        post "#{base}/chats/#{chat.id}/messages", params: {content: "/compact"}
        expect(response).to redirect_to("#{base}/chats/#{chat.id}")
        expect(flash[:alert]).to eq("Wait until the model's done to compact the chat.")
        expect(chat.queued_messages).to be_empty
        post "#{base}/chats/#{chat.id}/compactions"
        expect(flash[:alert]).to eq("Wait until the model's done to compact the chat.")

        post "#{base}/chats", params: {content: "/compact"}
        expect(flash[:alert]).to eq("There's nothing to compact yet")
      end

      it "shows where it happened, the messages before it as they were, and loads its summary when I ask" do
        compaction = chat.compact!("the greeting")
        get "#{base}/chats/#{chat.id}"
        expect(page.at_css("#message_#{compaction.id}").text.squish).to eq("Compacting by qwen3:30b: the greeting")
        expect(page.at_css("#message_#{compaction.id} [popovertarget]")).to be_nil

        compaction.update!(content: "We **greeted**")
        chat.compacted!(compaction)
        get "#{base}/chats/#{chat.id}"
        expect(page.css(".message").map { it["data-role"] }).to eq(%w[user assistant compaction])
        expect(page.text).to include("Hello.")
        divider = page.at_css("#message_#{compaction.id}")
        expect(divider.at_css(".compaction").text.squish).to eq("Compacted by qwen3:30b: the greeting")
        expect(divider.text).not_to include("greeted")
        popover = divider.at_css("[popover]")
        expect(divider.at_css("button[popovertarget='#{popover["id"]}']")).to be_present
        frame = popover.at_css("turbo-frame[loading=lazy]")
        expect(frame["src"]).to eq("#{base}/chats/#{chat.id}/compactions/#{compaction.id}")

        get frame["src"], headers: {"Turbo-Frame" => frame["id"]}
        expect(page.at_css("turbo-frame##{frame["id"]} strong").text).to eq("greeted")
        expect(page.text).to include("the greeting")

        message = chat.messages.first
        get "#{base}/chats/#{chat.id}/compactions/#{message.id}"
        expect(response).to have_http_status(:not_found)
      end
    end

    describe "a tool call waiting on me" do
      let!(:call) do
        chat.update!(status: "waiting")
        chat.messages.create!(role: "assistant").tool_calls.create!(call_id: "c1", name: "execute_ruby",
          arguments: {code: "puts 1"}, status: "waiting", question: "Run this script?")
      end

      it "shows Run and Reject" do
        get "#{base}/chats/#{chat.id}"
        approval = page.at_css("#tool_call_#{call.id} .approval")
        expect(approval.css("form").map { |form| form["action"] })
          .to eq(["#{base}/chats/#{chat.id}/tool_calls/#{call.id}/approve", "#{base}/chats/#{chat.id}/tool_calls/#{call.id}/reject"])
        expect(page.at_css("#tool_call_#{call.id}").key?("open")).to be(true)
        expect(page.at_css("#status_chat_#{chat.id}").text).to include("Waiting for your approval")
      end

      it "runs it once approved" do
        expect { post "#{base}/chats/#{chat.id}/tool_calls/#{call.id}/approve" }.to have_enqueued_job(ChatReplyJob)
        expect(call.reload.decision).to eq("run")
      end

      it "rejects it, with my reason" do
        post "#{base}/chats/#{chat.id}/tool_calls/#{call.id}/reject", params: {reason: "Too risky"}
        expect(call.reload).to have_attributes(decision: "reject", reason: "Too risky")
      end

      it "stops waiting when stopped" do
        post "#{base}/chats/#{chat.id}/stop"
        expect(chat.reload.status).to eq("idle")
        expect(call.reload.status).to eq("stopped")
      end
    end

    it "changes the chat's model, to one that can be picked, and auto-run" do
      other = server.llm_models.create!(model_id: "gemma", enabled: true)
      patch "#{base}/chats/#{chat.id}", params: {chat: {llm_model_id: other.id, auto_run: "1"}}
      expect(chat.reload).to have_attributes(llm_model: other, llm_model_name: "gemma", auto_run: true)

      disabled = server.llm_models.create!(model_id: "off")
      patch "#{base}/chats/#{chat.id}", params: {chat: {llm_model_id: disabled.id}}
      expect(chat.reload.llm_model).to eq(other)
    end

    it "switches the chat's auto-compaction, from its ⋮ menu, without leaving the chat" do
      patch "#{base}/chats/#{chat.id}", params: {chat: {auto_compact: "0"}}, as: :turbo_stream
      expect(response).to have_http_status(:ok)
      expect(chat.reload.auto_compact).to be(false)
      patch "#{base}/chats/#{chat.id}", params: {chat: {auto_compact: "1"}}
      expect(chat.reload.auto_compact).to be(true)
    end

    it "switches Notify when done, from its ⋮ menu, without leaving the chat" do
      expect(chat.notify_when_done).to be(false)
      patch "#{base}/chats/#{chat.id}", params: {chat: {notify_when_done: "1"}}, as: :turbo_stream
      expect(response).to have_http_status(:ok)
      expect(chat.reload.notify_when_done).to be(true)
      patch "#{base}/chats/#{chat.id}", params: {chat: {notify_when_done: "0"}}
      expect(chat.reload.notify_when_done).to be(false)
    end

    it "changes the chat's effort, to one claude takes" do
      patch "#{base}/chats/#{chat.id}", params: {chat: {effort: "max"}}
      expect(chat.reload.effort).to eq("max")

      patch "#{base}/chats/#{chat.id}", params: {chat: {effort: "extreme"}}
      expect(flash[:alert]).to eq("That effort can't be picked")
      expect(chat.reload.effort).to eq("max")
    end

    it "archives a chat, shown read-only, and unarchives it" do
      post "#{base}/chats/#{chat.id}/archive"
      expect(response).to redirect_to(rbbot)
      expect(chat.reload).to be_archived

      get "#{base}/chats/#{chat.id}"
      expect(page.at_css("form[action$='/messages']")).to be_nil
      expect(page.css("form[action$='/unarchive']").size).to eq(2)

      post "#{base}/chats/#{chat.id}/unarchive"
      expect(chat.reload).not_to be_archived
    end

    describe "a long chat's history" do
      let!(:messages) { Array.new(20) { |i| chat.messages.create!(role: "user", content: "Message #{i}") } }
      let(:chat_path) { "#{base}/chats/#{chat.id}" }

      before { stub_const("ChatHistory::PAGE", 8) }

      def shown = page.css(".message").map { it["id"] }
      def ids(range) = messages[range].map { "message_#{it.id}" }

      it "opens with its end, after a marker that loads the page before it, and so on to the start" do
        get chat_path
        expect(shown).to eq(ids(12..19))
        marker = page.at_css("#older_chat_#{chat.id}[data-chat-target=older]")
        expect(marker["data-url"]).to eq("#{chat_path}/messages?before=#{messages[12].id}")

        get marker["data-url"]
        expect(response.body).not_to include("<html")
        expect(shown).to eq(ids(4..11))
        get page.at_css("#older_chat_#{chat.id}")["data-url"]
        expect(shown).to eq(ids(0..3))
        expect(page.at_css("#older_chat_#{chat.id}")).to be_nil
      end

      it "opens from the message a link names" do
        get chat_path, params: {at: "message_#{messages[3].id}"}
        expect(shown).to eq(ids(3..19))
        expect(page.at_css("#older_chat_#{chat.id}")["data-url"]).to end_with("before=#{messages[3].id}")
      end
    end
  end
end
