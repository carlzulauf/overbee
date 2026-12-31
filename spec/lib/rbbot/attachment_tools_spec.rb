require "rails_helper"

# list_attachments, read_attachment, upload_attachment and share_attachment, through
# Rbbot::Tools.call, as the model calls them, in a chat's project
RSpec.describe "Rbbot's attachment tools" do
  let(:directory) { Dir.mktmpdir("rbbot") }
  let(:project) { hosts(:local).projects.create!(key: "app", directory:) }
  let(:chat) { project.chats.create! }
  let(:decisions) { [] }
  let(:approver) do
    lambda do |kind, payload, _context|
      decisions << [kind, payload]
      approve ? Rbbot::Approval.approve : Rbbot::Approval.reject("Not that one")
    end
  end
  let(:approve) { true }
  let(:context) { Rbbot::Context.new(host: hosts(:local), directory:, chat:, approver:) }

  after { FileUtils.rm_rf(directory) }

  def call(name, arguments) = Rbbot::Tools.call(name, arguments, context)

  def png(width, height) = "\x89PNG\r\n\x1A\n\x00\x00\x00\rIHDR".b + [width, height].pack("NN") + "\x08\x02\x00\x00\x00 pixels".b

  def attach(filename, content_type, data = "data", to: project, metadata: {})
    blob = ActiveStorage::Blob.create_and_upload!(io: StringIO.new(data), filename:, content_type:, identify: false, metadata:)
    to.uploads.attach(blob)
    to.uploads.find_by!(blob_id: blob.id)
  end

  it "are there only in a chat" do
    expect(Rbbot::Tools.available(context).map(&:name)).to include("list_attachments", "read_attachment", "share_attachment", "upload_attachment")
    without = Rbbot::Context.new(host: hosts(:local), directory:)
    expect(Rbbot::Tools.available(without).map(&:name)).not_to include("list_attachments", "read_attachment", "share_attachment", "upload_attachment")
  end

  describe "list_attachments" do
    it "lists them newest first, with where each came from and the Markdown to show it" do
      log = attach("access.log", "text/plain", "x" * 2048)
      chart = travel(1.minute) { attach("chart.png", "image/png", metadata: {"source" => "rbbot", "chat_id" => chat.id}) }
      clip = travel(2.minutes) { attach("clip [1].mp4", "video/mp4", metadata: {"source" => "rbbot", "chat_id" => chat.id + 1}) }
      lines = call("list_attachments", {}).lines.map(&:rstrip)
      expect(lines.size).to eq(3)
      expect(lines.map { it.split(/\s{2,}/) }.map { [it[0], it[1], it[2], it[3], it[5], it[6]] }).to eq([
        [clip.id.to_s, "clip [1].mp4", "video/mp4", "4 Bytes", "from chat #{chat.id + 1}", "![clip \\[1\\].mp4](attachment:#{clip.id})"],
        [chart.id.to_s, "chart.png", "image/png", "4 Bytes", "from this chat", "![chart.png](attachment:#{chart.id})"],
        [log.id.to_s, "access.log", "text/plain", "2 KB", "from the user", "[access.log](attachment:#{log.id})"]
      ])
      expect(lines.first.index("video/mp4")).to eq(lines.last.index("text/plain"))
    end

    it "filters by name and type, and pages" do
      attach("Report.PDF", "application/pdf")
      attach("a.png", "image/png")
      attach("b.png", "image/png")
      attach("100%.txt", "text/plain")
      expect(call("list_attachments", {"query" => "report"})).to include("Report.PDF")
      expect(call("list_attachments", {"query" => "%"}).lines.size).to eq(1)
      expect(call("list_attachments", {"type" => "IMAGE"}).lines.size).to eq(2)
      expect(call("list_attachments", {"query" => "zzz"})).to eq("No attachments match.")

      first = call("list_attachments", {"limit" => 3})
      expect(first.lines.last).to eq("More: offset 3")
      expect(call("list_attachments", {"limit" => 3, "offset" => 3})).to include("Report.PDF").and(satisfy { !it.include?("More") })
    end

    it "lists only the chat's project's" do
      attach("theirs.png", "image/png", to: hosts(:local).projects.create!(key: "other", directory: "/x"))
      expect(call("list_attachments", {})).to eq("No attachments.")
    end
  end

  describe "read_attachment" do
    it "reads text as read_file does" do
      csv = attach("data.csv", "text/csv", "a,b\n1,2\n3,4\n")
      expect(call("read_attachment", {"id" => csv.id})).to eq("     1\ta,b\n     2\t1,2\n     3\t3,4\n")
      expect(call("read_attachment", {"id" => csv.id, "offset" => 2, "limit" => 1})).to eq("     2\t1,2\n[… more lines follow; read on from offset 3]\n")
    end

    it "reads JSON, and a file of no particular type that's text" do
      expect(call("read_attachment", {"id" => attach("a.json", "application/json", "{}").id})).to eq("     1\t{}\n")
      expect(call("read_attachment", {"id" => attach("notes", "application/octet-stream", "hi").id})).to eq("     1\thi\n")
    end

    it "says what a binary file is, and how to work on it" do
      zip = attach("logs.zip", "application/zip", "PK\x03\x04\x00\x00".b)
      expect(call("read_attachment", {"id" => zip.id})).to eq(
        "logs.zip (application/zip, 6 Bytes) isn't text, so it can't be read here. Give save_to, a path on the host, to copy it there and work on it with a script."
      )
    end

    it "gives an image to a model that can be shown one" do
      shot = attach("shot.png", "image/png", png(1100, 700))
      expect(call("read_attachment", {"id" => shot.id})).to start_with("shot.png (image/png, 36 Bytes) is an image, which this chat's model can't be shown.")
      context.images = true
      image = call("read_attachment", {"id" => shot.id})
      expect(image).to be_a(Rbbot::Image).and have_attributes(path: "shot.png", media_type: "image/png", width: 1100, height: 700)
      expect(image.data.unpack1("m0")).to eq(png(1100, 700))
    end

    it "doesn't find another project's" do
      theirs = attach("theirs.txt", "text/plain", to: hosts(:local).projects.create!(key: "other", directory: "/x"))
      expect(call("read_attachment", {"id" => theirs.id})).to eq("Error: there's no attachment #{theirs.id} in this project. list_attachments lists them.")
    end

    describe "save_to" do
      it "copies it onto the host once approved, recording the copy without the bytes" do
        shot = attach("shot.png", "image/png", png(10, 10))
        result = call("read_attachment", {"id" => shot.id, "save_to" => "out/shot.png"})
        expect(result).to eq("Saved shot.png (36 Bytes) to #{File.join(directory, "out/shot.png")}.")
        expect(File.binread(File.join(directory, "out/shot.png"))).to eq(png(10, 10))
        kind, payload = decisions.sole
        expect(kind).to eq(:transfer)
        expect(payload[:summary]).to eq("Copy attachment #{shot.id}, shot.png (image/png, 36 Bytes), to out/shot.png on local")
        script = Script.last
        expect(script).to have_attributes(tool: "read_attachment", status: "ran", exit_status: 0, chat_id: chat.id)
        expect(script.source).to include(%(File.expand_path("out/shot.png")))
        expect(script.stdout).to start_with("Copy attachment #{shot.id}, shot.png (image/png, 36 Bytes), to out/shot.png on local: 36 Bytes copied\n")
        expect(script.stdout).not_to include("PNG")
      end

      context "declined" do
        let(:approve) { false }

        it "copies nothing" do
          shot = attach("shot.png", "image/png", png(10, 10))
          expect(call("read_attachment", {"id" => shot.id, "save_to" => "shot.png"})).to eq("The copy wasn't made: Not that one.")
          expect(Dir.children(directory)).to be_empty
          expect(Script.last.status).to eq("declined")
        end
      end
    end
  end

  describe "upload_attachment" do
    it "uploads a file from the host once approved, typed by its bytes and marked as the model's" do
      File.binwrite(File.join(directory, "shot"), png(1100, 700))
      context.tool_call_id = 7
      result = call("upload_attachment", {"path" => "shot", "name" => "the shot.png"})
      upload = project.uploads.sole
      expect(result).to eq("Uploaded shot as attachment #{upload.id}, the shot.png (image/png, 36 Bytes). " \
        "Show it in your reply with: ![the shot.png](attachment:#{upload.id})")
      expect(upload.download).to eq(png(1100, 700))
      expect(upload.blob.metadata).to include("source" => "rbbot", "chat_id" => chat.id, "tool_call_id" => 7)
      expect(decisions.sole.last[:summary]).to eq("Upload shot from local to app's attachments as the shot.png")
      expect(Script.last).to have_attributes(tool: "upload_attachment", status: "ran", stdout: "Upload shot from local to app's attachments as the shot.png: 36 Bytes copied\n")
    end

    it "names it after the file, and finds its type from its bytes" do
      File.write(File.join(directory, "notes.txt"), "hello\n")
      call("upload_attachment", {"path" => File.join(directory, "notes.txt")})
      expect(project.uploads.sole).to have_attributes(filename: ActiveStorage::Filename.new("notes.txt"), content_type: "text/plain")
    end

    it "says why it couldn't" do
      expect(call("upload_attachment", {"path" => "nope.png"})).to eq("Error: nope.png isn't a file")
      stub_const("Attachments::LIMIT", 10)
      File.write(File.join(directory, "big.txt"), "x" * 11)
      expect(call("upload_attachment", {"path" => "big.txt"})).to eq("Error: big.txt is 11 bytes, over the 10 Bytes an attachment can be")
      expect(project.uploads).to be_empty
    end

    context "declined" do
      let(:approve) { false }

      it "uploads nothing" do
        File.write(File.join(directory, "notes.txt"), "hello\n")
        expect(call("upload_attachment", {"path" => "notes.txt"})).to eq("The copy wasn't made: Not that one.")
        expect(project.uploads).to be_empty
      end
    end
  end

  describe "share_attachment" do
    before { Setting.public_url = "https://overbee.example.com" }

    it "shares one publicly once approved, with its links and the Markdown that shows an image on GitHub" do
      shot = attach("shot [1].png", "image/png", png(10, 10))
      result = call("share_attachment", {"id" => shot.id})
      share = AttachmentShare.shared.sole
      url = "https://overbee.example.com/s/#{share.slug}"
      expect(result).to eq("Shared shot [1].png (image/png, 36 Bytes) publicly. Its page: #{url}\nIts file: #{url}/file\n" \
        "Markdown for GitHub: ![shot \\[1\\].png](#{url}/file)")
      expect(decisions.sole).to eq([:share, {summary: "Share shot [1].png (image/png, 36 Bytes) publicly, at #{url}"}])
      expect(call("share_attachment", {"id" => shot.id})).to start_with("shot [1].png (image/png, 36 Bytes) is already shared publicly. Its page: #{url}\n")
      expect(decisions.size).to eq(1)
    end

    it "links to a video's page, which plays it, as GitHub only links to one" do
      clip = attach("clip.mp4", "video/mp4")
      url = call("share_attachment", {"id" => clip.id})[%r{Its page: (\S+)}, 1]
      expect(call("share_attachment", {"id" => clip.id})).to end_with("Markdown for GitHub: [clip.mp4](#{url})")
    end

    it "stops sharing one without asking, keeping its slug for next time" do
      shot = attach("shot.png", "image/png")
      call("share_attachment", {"id" => shot.id})
      slug = AttachmentShare.sole.slug
      expect(call("share_attachment", {"id" => shot.id, "public" => false})).to eq("shot.png (image/png, 4 Bytes) is no longer shared: its links are gone.")
      expect(AttachmentShare.sole).to have_attributes(public: false, slug:)
      expect(call("share_attachment", {"id" => shot.id, "public" => false})).to eq("shot.png (image/png, 4 Bytes) isn't shared.")
      expect(decisions.size).to eq(1)
    end

    it "doesn't share without a public URL, nor another project's" do
      shot = attach("shot.png", "image/png")
      Setting.public_url = ""
      expect(call("share_attachment", {"id" => shot.id})).to start_with("Error: there's no public URL for overbee")
      theirs = attach("theirs.png", "image/png", to: hosts(:local).projects.create!(key: "other", directory: "/x"))
      expect(call("share_attachment", {"id" => theirs.id})).to eq("Error: there's no attachment #{theirs.id} in this project. list_attachments lists them.")
      expect(AttachmentShare.shared).to be_empty
      expect(decisions).to be_empty
    end

    context "declined" do
      let(:approve) { false }

      it "shares nothing" do
        shot = attach("shot.png", "image/png")
        expect(call("share_attachment", {"id" => shot.id})).to eq("Error: sharing was declined: Not that one.")
        expect(AttachmentShare.shared).to be_empty
      end
    end
  end
end
