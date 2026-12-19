require "rails_helper"

RSpec.describe MessageComponent, type: :component do
  let(:chat) { hosts(:local).projects.create!(key: "app", directory: "/src/app").chats.create! }

  it "puts mine in a bubble on the right, as typed" do
    page = render_inline(described_class.new(message: chat.messages.create!(role: "user", content: "# not a heading")))
    expect(page.at_css(".message")["data-role"]).to eq("user")
    expect(page.at_css(".chat.chat-end .chat-bubble").text).to eq("# not a heading")
  end

  it "renders the model's as Markdown, full width, with its thinking, tool calls and figures" do
    message = chat.messages.create!(role: "assistant", content: "# Done", thinking: "Hmm", llm_model_name: "qwen3:30b",
      tokens_per_second: 41, context_tokens: 12000, context_length: 131072, output_tokens: 10)
    message.tool_calls.create!(call_id: "c1", name: "read_file", arguments: {"path" => "a.rb"}, status: "done")
    page = render_inline(described_class.new(message:))

    expect(page.at_css(".chat")).to be_nil
    expect(page.at_css("details.thinking").text).to include("Hmm")
    expect(page.at_css("details.thinking")["id"]).to eq("thinking_message_#{message.id}")
    expect(page.at_css(".markdown h1").text).to eq("Done")
    expect(page.at_css("details.tool-call")).to be_present
    expect(page.at_css("p.text-xs").text).to eq("qwen3:30b · 41 tok/s · 12k / 128k")
    expect(page.at_css(".message")["data-version"].to_i).to eq(message.reload.broadcast_version)
  end

  it "shows the project's attachments in the model's reply" do
    chat.project.uploads.attach(io: StringIO.new("png"), filename: "chart.png", content_type: "image/png", identify: false)
    upload = chat.project.uploads.last
    message = chat.messages.create!(role: "assistant", content: "![the chart](attachment:#{upload.id})")
    img = render_inline(described_class.new(message:)).at_css(".markdown img")
    expect(img["src"]).to eq("/hosts/local/projects/app/uploads/#{upload.id}")
    expect(img["id"]).to eq("message_#{message.id}_media_0")
  end

  it "shows the files I attached in my bubble, and the rest as typed" do
    chat.project.uploads.attach(io: StringIO.new("png"), filename: "shot.png", content_type: "image/png", identify: false)
    shot = chat.project.uploads.last
    content = "<b>Look</b>\n[Attached: shot.png (image/png, 3 Bytes), attachment:#{shot.id}]\n[Attached: gone.txt (text/plain, 1 Byte), attachment:999999]\nThanks"
    message = chat.messages.create!(role: "user", content:)
    bubble = render_inline(described_class.new(message:)).at_css(".chat-bubble")
    img = bubble.at_css(".attached img")
    expect(img["src"]).to eq("/hosts/local/projects/app/uploads/#{shot.id}")
    expect(img["id"]).to eq("message_#{message.id}_attached_0_media_0")
    expect(bubble.css("b")).to be_empty
    expect(bubble.text).to start_with("<b>Look</b>\n")
    expect(bubble.text).to include("[Attached: gone.txt (text/plain, 1 Byte), attachment:999999]\nThanks")
  end

  it "links the URLs in mine, without their scheme, badging those to http" do
    message = chat.messages.create!(role: "user", content: "See https://example.com/a and http://example.com/b.")
    bubble = render_inline(described_class.new(message:)).at_css(".chat-bubble")
    expect(bubble.css("a").map(&:text)).to eq(%w[example.com/a example.com/b])
    expect(bubble.css("a").map { it["href"] }).to eq(%w[https://example.com/a http://example.com/b])
    expect(bubble.at_css("a + .insecure-badge").previous_element["href"]).to eq("http://example.com/b")
    expect(bubble.text).to eq("See example.com/a and example.com/binsecure.")
  end

  it "marks a reply that only called tools, which goes when tools are hidden" do
    message = chat.messages.create!(role: "assistant", thinking: "Hmm", output_tokens: 5)
    expect(render_inline(described_class.new(message:)).at_css(".message")["data-tools-only"]).to be_nil

    message.tool_calls.create!(call_id: "c1", name: "read_file", arguments: {"path" => "a.rb"}, status: "done")
    expect(render_inline(described_class.new(message: message.reload)).at_css(".message")).to have_attribute("data-tools-only")

    message.update!(content: "Read it.")
    expect(render_inline(described_class.new(message:)).at_css(".message")["data-tools-only"]).to be_nil
  end

  it "shows a compaction as a line, with its summary behind an eye once it's written, or as stopped" do
    chat.messages.create!(role: "user", content: "Hi")
    message = chat.messages.create!(role: "compaction", llm_model_name: "qwen3:30b")
    page = render_inline(described_class.new(message:))
    expect(page.at_css(".compaction").text.squish).to eq("Compacting by qwen3:30b")
    expect(page.at_css(".compaction .loading")).to be_present
    expect(page.at_css("[popover]")).to be_nil

    message.update!(content: "The summary")
    chat.compacted!(message)
    page = render_inline(described_class.new(message: message.reload))
    expect(page.at_css(".compaction").text.squish).to eq("Compacted by qwen3:30b")
    expect(page.at_css("[popover] turbo-frame[loading=lazy]")).to be_present
    expect(page.text).not_to include("The summary")

    message.update!(interrupted: true, compacted: true)
    page = render_inline(described_class.new(message: message.reload))
    expect(page.at_css(".compaction").text.squish).to eq("Compaction stopped by qwen3:30b")
    expect(page.at_css("[popover]")).to be_nil
  end

  it "says why a compaction overbee did by itself happened, once it's done" do
    chat.messages.create!(role: "user", content: "Hi")
    message = chat.messages.create!(role: "compaction", llm_model_name: "qwen3:30b", trigger: "before_message", trigger_tokens: 402_118)
    label = -> { render_inline(described_class.new(message: message.reload)).at_css(".compaction").text.squish }
    expect(label.call).to eq("Compacting by qwen3:30b")

    message.update!(content: "The summary")
    chat.compacted!(message)
    expect(label.call).to eq("Compacted before your message, at 402k, by qwen3:30b")
    message.update!(trigger: "mid_reply", trigger_tokens: 405_000)
    expect(label.call).to eq("Compacted mid-reply, at 405k, by qwen3:30b")
    message.update!(trigger: "overflow", llm_model_name: nil)
    expect(label.call).to eq("Compacted when the context overflowed")
    message.update!(trigger: "manual")
    expect(label.call).to eq("Compacted")
  end

  it "shows a reply that's just started as dots, and an interrupted one as such" do
    message = chat.messages.create!(role: "assistant", llm_model_name: "qwen3:30b")
    expect(render_inline(described_class.new(message:)).at_css(".loading")).to be_present

    message.update!(content: "Half", interrupted: true)
    expect(render_inline(described_class.new(message:)).at_css("p.text-xs").text).to eq("qwen3:30b · interrupted")
  end
end
