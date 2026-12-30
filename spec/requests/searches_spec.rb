require "rails_helper"
require_relative "../support/sign_in_helpers"

RSpec.describe "the global search", type: :request do
  let(:overbee) { hosts(:local).projects.create!(key: "overbee", directory: "/src/overbee") }
  let(:dotfiles) { hosts(:remote).projects.create!(key: "dotfiles", directory: "/src/dotfiles") }

  def attach(project, filename, at:)
    blob = ActiveStorage::Blob.create_and_upload!(io: StringIO.new("data"), filename:, content_type: "image/png")
    project.uploads.attach(blob)
    project.uploads.attachments.find_by(blob_id: blob.id).tap { it.update!(created_at: at) }
  end

  def chat(project, title, at:, content: nil)
    project.chats.create!(title:, last_message_at: at).tap do |chat|
      chat.messages.create!(role: "user", content:, created_at: at) if content
    end
  end

  def page = Nokogiri::HTML(response.body)

  def titles = page.css("[aria-label='Search results'] li a.font-medium").map(&:text)

  before do
    sign_in
    # Results show their project's directory under its host's home
    allow_any_instance_of(Host).to receive(:home) { "/home/carl" }
  end

  it "lists recent attachments and chats across projects before a search" do
    attach(overbee, "old.png", at: 2.days.ago)
    attach(dotfiles, "new.png", at: 1.hour.ago)
    chat(overbee, "Tidy the models", at: 1.day.ago)
    chat(dotfiles, "Fix the shell", at: 1.minute.ago)
    get "/search"

    expect(response).to have_http_status(:ok)
    expect(page.css("[aria-label='Recent attachments'] li a.font-medium").map(&:text)).to eq(%w[new.png old.png])
    expect(page.css("[aria-label='Recent chats'] li a.font-medium").map(&:text)).to eq(["Fix the shell", "Tidy the models"])
    expect(page.at_css("[aria-label='Recent chats'] li").text).to include("dotfiles@remote")
  end

  it "finds attachments by filename and chats by title or message, newest first" do
    attach(overbee, "invoice-march.pdf", at: 3.days.ago)
    attach(dotfiles, "invoice-april.png", at: 1.hour.ago)
    attach(dotfiles, "chart.png", at: 1.minute.ago)
    chat(overbee, "Invoices to send", at: 2.days.ago)
    messaged = chat(dotfiles, "Accounts", at: 1.day.ago, content: "Where did the invoice go?")
    chat(overbee, "Unrelated", at: 1.minute.ago, content: "nothing here")
    get "/search", params: {q: "invoice"}

    expect(titles).to eq(["invoice-april.png", "Accounts", "Invoices to send", "invoice-march.pdf"])
    result = page.css("[aria-label='Search results'] li")[1]
    expect(result.at_css("mark").text.downcase).to eq("invoice")
    expect(result.at_css("a.font-medium")["href"]).to eq("/hosts/remote/projects/dotfiles/chats/#{messaged.id}?at=message_#{messaged.messages.last.id}#message_#{messaged.messages.last.id}")
  end

  it "shows a chat once, at its newest matching message" do
    chatty = chat(overbee, "Talk", at: 1.minute.ago)
    chatty.messages.create!(role: "user", content: "the gemfile", created_at: 2.hours.ago)
    newest = chatty.messages.create!(role: "assistant", content: "the gemfile again", created_at: 1.hour.ago)
    get "/search", params: {q: "gemfile"}

    expect(titles).to eq(["Talk"])
    expect(page.at_css("[aria-label='Search results'] li a.font-medium")["href"]).to end_with("#message_#{newest.id}")
  end

  it "leaves out disabled machines' projects" do
    attach(dotfiles, "invoice.png", at: 1.hour.ago)
    hosts(:remote).update!(enabled: false)
    get "/search", params: {q: "invoice"}

    expect(titles).to be_empty
    expect(response.body).to include("Nothing matches")
  end

  it "answers the machines page's frame with nothing until something's typed" do
    get "/search", params: {q: "", inline: 1}, headers: {"Turbo-Frame" => "inline_search_results"}

    frame = page.at_css("turbo-frame#inline_search_results")
    expect(frame.text.strip).to be_empty
    expect(response.body).not_to include("<html")
  end

  it "answers the machines page's frame with the newest results and a way to all of them" do
    12.times { attach(overbee, "shot-#{it}.png", at: it.hours.ago) }
    get "/search", params: {q: "shot", inline: 1}, headers: {"Turbo-Frame" => "inline_search_results"}

    expect(titles.size).to eq(10)
    expect(titles.first).to eq("shot-0.png")
    expect(page.text).to include("12 results")
    expect(page.at_css("a[href='/search?q=shot']").text).to eq("Open search")
  end

  it "puts the search on the machines page and in the account menu" do
    allow_any_instance_of(Tmux).to receive(:windows).and_return([])
    get "/"

    form = page.at_css("form[action='/search']")
    expect(form["data-turbo-frame"]).to eq("inline_search_results")
    expect(form.at_css("input[name=inline]")).to be_present
    expect(page.at_css("turbo-frame#inline_search_results")).to be_present
    expect(page.at_css("#account-menu a[href='/search']").text).to include("Search")
  end
end
