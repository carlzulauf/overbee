require "rails_helper"

RSpec.describe "Ruby processes' components", type: :component do
  let(:project) { hosts(:local).projects.create!(key: "app", directory: "/src/app") }
  let(:chat) { project.chats.create!(title: "Counting") }

  def track(**info)
    RubyProcess.track!(host: hosts(:local), name: "chat-#{chat.id}", chat:,
      info: {"pid" => 41, "started_at" => 2.hours.ago.iso8601, "scripts" => 3, "memory" => 52_428_800, **info})
  end

  describe RubyProcessRowComponent do
    it "has whose it is, its age, memory and scripts, its REPL and a way to end it" do
      row = render_inline(described_class.new(process: track)).at_css("li")
      expect(row.text.squish).to include("Counting", "2 hours · 50 MB · 3 scripts")
      expect(row.at_css(".status-success")).to be_present
      expect(row.at_css("a")["href"]).to eq("/hosts/local/projects/app/ruby/chat-#{chat.id}")
      expect(row.at_css("form input[name=_method]")["value"]).to eq("delete")
    end

    it "leaves out what it doesn't know, and marks an attached REPL" do
      row = render_inline(described_class.new(process: track("memory" => nil, "scripts" => 0, "repl" => true))).at_css("li")
      expect(row.css(".opacity-60").last.text.strip).to eq("2 hours")
      expect(row.at_css(".status-info")).to be_present
    end
  end

  it "lists them in the sidebar, hidden while there are none" do
    expect(render_inline(RubyProcessesSidebarComponent.new(project:)).at_css("div")["class"]).to eq("hidden")
    track
    sidebar = render_inline(RubyProcessesSidebarComponent.new(project:)).at_css("div")
    expect(sidebar["id"]).to eq(RubyProcessesSidebarComponent.target(project))
    expect(sidebar.css("li").size).to eq(1)
  end

  it "lists them on the project's page, or says there are none" do
    expect(render_inline(RubyProcessesListComponent.new(project:)).text).to include("None running.")
    track
    expect(render_inline(RubyProcessesListComponent.new(project:)).css("li").size).to eq(1)
  end

  it "replaces both lists as one changes, rather than failing quietly" do
    expect(Rails.logger).not_to receive(:warn)
    expect { track }
      .to have_broadcasted_to("#{project.to_gid_param}:chats").with(a_string_including(%(target="ruby_processes_project_#{project.id}"), "Counting"))
      .and have_broadcasted_to("#{project.to_gid_param}:ruby_processes").with(a_string_including(%(target="ruby_processes_list_project_#{project.id}"), "Counting"))
  end
end

RSpec.describe ChatItemComponent, type: :component do
  let(:chat) { hosts(:local).projects.create!(key: "app", directory: "/src/app").chats.create!(title: "Counting") }

  def item(**options) = render_inline(described_class.new(chat: chat.reload, **options)).at_css("li")

  it "is the chat in the sidebar, its own item to replace, active if it's the current one" do
    found = item
    expect(found["id"]).to eq(described_class.target(chat))
    expect(found.at_css("a").text.strip).to eq("Counting")
    expect(found.at_css("a")["class"]).to be_nil
    expect(item(current: chat).at_css("a")["class"]).to eq("menu-active")
  end

  it "carries what the sidebar orders it by, in milliseconds" do
    chat.update!(last_message_at: Time.zone.at(1_700_000_000.25))
    expect(item.to_h).to include("data-active-since" => "", "data-last-at" => "1700000000250")
    chat.update!(status: "generating", active_since: Time.zone.at(1_700_000_100))
    expect(item["data-active-since"]).to eq("1700000100000")
  end

  it "is marked while the model works on it, waits on me, or failed" do
    expect(item.at_css("a > span").next_element).to be_nil
    chat.update!(status: "generating")
    expect(item.at_css("[aria-label=Working]")).to be_present
    chat.update!(status: "waiting")
    expect(item.at_css(".badge-warning").text).to eq("?")
    chat.update!(status: "failed")
    expect(item.at_css(".status-error")).to be_present
  end

  it "shows a clock before the title while the model waits to be woken, and not once it's over" do
    expect(item.at_css("[aria-label=Waiting]")).to be_nil
    wait = ChatWait.start!(chat:, note: "Check CI", minutes: 10)
    marker = item.at_css("a > [aria-label=Waiting]")
    expect(marker.at_css("svg")).to be_present
    expect(marker.next_element.text).to eq("Counting")
    wait.cancel!
    expect(item.at_css("[aria-label=Waiting]")).to be_nil
  end

  it "is replaced in the sidebar as its wait starts and ends" do
    stream = "#{chat.project.to_gid_param}:chats"
    expect { ChatWait.start!(chat:, note: "Check CI", minutes: 10) }
      .to have_broadcasted_to(stream).with(a_string_including(%(target="#{described_class.target(chat)}"), "Waiting to be woken"))
    expect { chat.pending_wait.cancel! }
      .to have_broadcasted_to(stream).with(a_string_including(%(target="#{described_class.target(chat)}")).and(satisfy { !it.include?("Waiting to be woken") }))
  end
end

RSpec.describe ChatListComponent, type: :component do
  let(:project) { hosts(:local).projects.create!(key: "app", directory: "/src/app") }

  it "marks each active chat that's waiting, preloading their waits" do
    waiting, other = project.chats.create!(title: "Waiting one"), project.chats.create!(title: "Other one")
    ChatWait.start!(chat: waiting, note: "Check CI", minutes: 10)
    page = render_inline(described_class.new(project:))
    expect(page.at_css("##{ChatItemComponent.target(waiting)} [aria-label=Waiting]")).to be_present
    expect(page.at_css("##{ChatItemComponent.target(other)} [aria-label=Waiting]")).to be_nil
  end
end
