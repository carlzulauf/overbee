require "rails_helper"

RSpec.describe ChatMenuComponent, type: :component do
  let(:project) { hosts(:local).projects.create!(key: "app", directory: "/src/app") }
  let(:chat) { project.chats.create!(title: "Fix the pipeline", slug: "fix-the-pipeline") }
  let(:base) { "/hosts/#{project.host.name}/projects/app/chats/#{chat.id}" }

  def menu = render_inline(described_class.new(chat:))

  it "has the chat's actions, its forms outside the menu, and its names inside it" do
    page = menu
    expect(page.css("#chat-menu > li > a, #chat-menu > li > button, #chat-menu > li > div > button").map { it.text.strip })
      .to eq(["New chat", "Ruby REPL", "Compact", "Export to file", "Send to machine…", "Archive"])
    settings = page.at_css("#chat-menu > li:first-child form#settings_chat_#{chat.id}")
    expect(settings["action"]).to eq(base)
    expect(settings.css("select").map { it["name"] }).to eq(["chat[llm_model_id]", "chat[effort]"])
    expect(page.at_css("form#chat-archive")["action"]).to eq("#{base}/archive")
    expect(page.at_css("form#chat-retitle")["action"]).to eq("#{base}/retitle")
    expect(page.at_css("form#chat-compact")["action"]).to eq("#{base}/compactions")
    expect(page.at_css("#chat-sends")["src"]).to eq("#{base}/sends")
    expect(page.at_css("#chat-menu > li##{ChatNamesComponent.target(chat)}")).to be_present
    expect(page.at_css("#chat-menu > li##{ChatCompactItemComponent.target(chat)}")).to be_present
  end

  it "has Notify when done, off for a new chat, saved to the chat as it's switched" do
    item = menu.at_css("#chat-menu > li##{ChatNotifyItemComponent.target(chat)}")
    expect(item.text.squish).to eq("Notify when done")
    expect(item.at_css("form")["action"]).to eq(base)
    toggle = item.at_css("input[type=checkbox][name='chat[notify_when_done]']")
    expect(toggle["checked"]).to be_nil

    chat.update!(notify_when_done: true)
    expect(menu.at_css("input[type=checkbox][name='chat[notify_when_done]']")["checked"]).to eq("checked")
  end

  it "has an archived chat unarchived, and not compacted" do
    chat.update!(archived_at: Time.current)
    page = menu
    expect(page.at_css("button[form=chat-archive]").text).to eq("Unarchive")
    expect(page.at_css("form#chat-archive")["action"]).to eq("#{base}/unarchive")
    expect(page.at_css("form#chat-compact, button[form=chat-compact]")).to be_nil
    expect(page.at_css("#chat-menu form[id^=settings]")).to be_nil
  end

  it "has a new chat's model, effort and connectors, for its form, and Save draft, without a chat's actions" do
    connector = Connector.create!(name: "monday", url: "https://mcp.monday.test/mcp", status: "connected")
    page = render_inline(described_class.new(project:))
    expect(page.css("#chat-menu select[form=new_chat]").map { it["name"] }).to eq(%w[llm_model_id effort])
    expect(page.at_css("#chat-menu input[type=checkbox][form=new_chat][name='connector_ids[]']")["value"]).to eq(connector.id.to_s)
    expect(page.at_css("#chat-menu button[form=new_chat][name=draft]").text.squish).to eq("Save draft")
    expect(page.css("#chat-menu > li").size).to eq(2)
    expect(page.at_css("#chat-send, form#chat-archive")).to be_nil
  end
end

RSpec.describe ChatCompactItemComponent, type: :component do
  let(:project) { hosts(:local).projects.create!(key: "app", directory: "/src/app") }
  let(:server) { ModelServer.new(name: "frix", base_url: "http://frix:11434/v1", kind: "ollama").tap { it.save!(validate: false) } }
  let(:model) { server.llm_models.create!(model_id: "qwen", enabled: true, context_length: 1_000_000) }
  let(:chat) { project.chats.create!(llm_model: model) }

  def item = render_inline(described_class.new(chat:)).at_css("li")

  it "has Compact on the left, and Auto, its own form, beside it, never inside the button" do
    found = item
    expect(found["id"]).to eq("compact_item_chat_#{chat.id}")
    button = found.at_css("div > button[form=chat-compact]")
    expect(button.text).to eq("Compact")
    expect(button.at_css("input")).to be_nil
    form = found.at_css("div > form.contents")
    expect(form["action"]).to eq("/hosts/#{project.host.name}/projects/app/chats/#{chat.id}")
    expect(form["data-action"]).to eq("change->auto-submit#submit")
    label = form.at_css("label.opacity-60")
    expect(label.text.squish).to eq("Auto")
    expect(label["title"]).to eq("Compact this chat by itself before the model's sent more than 400k tokens")
    toggle = label.at_css("input[type=checkbox][name='chat[auto_compact]']")
    expect(toggle["checked"]).to eq("checked")
    expect(toggle["aria-label"]).to eq("Compact automatically")
    expect(toggle["disabled"]).to be_nil
    expect(form.at_css("input[type=hidden][name='chat[auto_compact]']")["value"]).to eq("0")
  end

  it "is off, and says why, when the model has no threshold" do
    chat.update!(auto_compact: false)
    expect(item.at_css("input[type=checkbox]")["checked"]).to be_nil

    model.update!(auto_compact: false)
    found = item
    expect(found.at_css("label")["title"]).to eq("qwen has auto-compaction off on the Models page")
    expect(found.at_css("input[type=checkbox]")["disabled"]).to eq("disabled")

    model.update!(auto_compact: true, context_length: nil)
    expect(item.at_css("label")["title"]).to eq("qwen's context length isn't known")
  end

  it "is broadcast to the chat's other tabs as it's switched" do
    expect { chat.update!(auto_compact: false) }.to have_broadcasted_to(chat.to_gid_param)
      .with(a_string_including(%(target="compact_item_chat_#{chat.id}")))
  end
end

RSpec.describe ChatNamesComponent, type: :component do
  let(:chat) { hosts(:local).projects.create!(key: "app", directory: "/src/app").chats.create!(title: "Fix the pipeline", slug: "fix-the-pipeline") }

  def names = render_inline(described_class.new(chat:)).at_css("li")

  it "has the title and slug to save, Regenerate beside each, and the command to resume the chat" do
    found = names
    expect(found["id"]).to eq("names_chat_#{chat.id}")
    expect(found.at_css("input[name=title]")["value"]).to eq("Fix the pipeline")
    expect(found.at_css("input[name=slug]")["value"]).to eq("fix-the-pipeline")
    expect(found.at_css("form[data-slug-check-url-value]")["data-slug-check-url-value"]).to end_with("/chats/#{chat.id}/slug_check")
    expect(found.css("button[form=chat-retitle]:not([disabled])").size).to eq(2)
    expect(found.at_css("input[readonly]")["value"]).to eq("rbbot --resume fix-the-pipeline")
    expect(found.css(".badge")).to be_empty
  end

  it "marks what's custom, and can't regenerate once both are" do
    chat.update!(title_custom: true)
    expect(names.css(".badge").size).to eq(1)
    expect(names.css("button[form=chat-retitle][disabled]")).to be_empty

    chat.update!(slug_custom: true)
    expect(names.css(".badge").size).to eq(2)
    expect(names.css("button[form=chat-retitle][disabled]").size).to eq(2)
  end
end
