require "rails_helper"

RSpec.describe ChatMenuComponent, type: :component do
  let(:project) { hosts(:local).projects.create!(key: "app", directory: "/src/app") }
  let(:chat) { project.chats.create!(title: "Fix the pipeline", slug: "fix-the-pipeline") }
  let(:base) { "/hosts/#{project.host.name}/projects/app/chats/#{chat.id}" }

  def menu = render_inline(described_class.new(chat:))

  it "has the chat's actions, its forms outside the menu, and its names inside it" do
    page = menu
    expect(page.css("#chat-menu > li > a, #chat-menu > li > button").map { it.text.strip })
      .to eq(["New chat", "Ruby REPL", "Compact", "Export to file", "Send to machine…", "Archive"])
    expect(page.at_css("form#chat-archive")["action"]).to eq("#{base}/archive")
    expect(page.at_css("form#chat-retitle")["action"]).to eq("#{base}/retitle")
    expect(page.at_css("form#chat-compact")["action"]).to eq("#{base}/compactions")
    expect(page.at_css("#chat-sends")["src"]).to eq("#{base}/sends")
    expect(page.at_css("#chat-menu > li##{ChatNamesComponent.target(chat)}")).to be_present
  end

  it "has an archived chat unarchived, and not compacted" do
    chat.update!(archived_at: Time.current)
    page = menu
    expect(page.at_css("button[form=chat-archive]").text).to eq("Unarchive")
    expect(page.at_css("form#chat-archive")["action"]).to eq("#{base}/unarchive")
    expect(page.at_css("form#chat-compact, button[form=chat-compact]")).to be_nil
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
