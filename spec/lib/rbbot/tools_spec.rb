require "rails_helper"

RSpec.describe Rbbot::Tools do
  let(:directory) { Dir.mktmpdir("rbbot") }
  let(:context) { Rbbot::Context.new(host: hosts(:local), directory:) }
  let(:no_skills) { Rbbot::SkillCatalog.new({}, server: {}) }

  before { allow(context).to receive(:skills).and_return(no_skills) }
  after { FileUtils.rm_rf(directory) }

  def call(name, arguments) = described_class.call(name, arguments, context)

  describe "the registry" do
    it "finds every tool in lib/rbbot/tools" do
      expect(described_class.all.map(&:name)).to eq(%w[activate_skill edit_file execute_ruby list_agents list_attachments list_models message_agent message_parent read_attachment read_file search_history share_attachment spawn_agent upload_attachment wait web_search])
    end

    it "leaves activate_skill out when there are no skills" do
      expect(described_class.available(context).map(&:name)).not_to include("activate_skill")
    end

    it "describes each tool as a chat completions function" do
      function = described_class.functions(context).find { |tool| tool[:function][:name] == "execute_ruby" }
      expect(function[:type]).to eq("function")
      expect(function[:function][:description]).to include("timeout of #{Rbbot::Runner::TIMEOUT} seconds")
      expect(function[:function][:description]).to end_with("These are loaded before every script, without a require:\n- `greet(name)` says hello.")
      expect(function[:function][:parameters]).to eq("type" => "object", "properties" => {"code" => {"type" => "string", "description" => "The Ruby script"}}, "required" => ["code"])
    end

    it "tells the model about a bad call rather than raising" do
      expect(call("nope", {})).to start_with("Error: there's no tool named \"nope\"")
      expect(call("execute_ruby", "{not json")).to start_with("Error: the arguments aren't valid JSON")
      expect(call("execute_ruby", "[1]")).to eq("Error: the arguments must be a JSON object.")
      expect(call("execute_ruby", {})).to eq("Error: execute_ruby needs code.")
    end
  end

  describe "execute_ruby" do
    it "runs the script as written, returning lint warnings and output" do
      body = (1..11).map { "  puts 'line'" }.join("\n")
      result = call("execute_ruby", {code: "def long\n#{body}\nend\nlong\nwarn 'done'"}.to_json)
      expect(result).to start_with("Exit status 0, in ")
      expect(result).not_to include("corrected")
      expect(result).to include("Lint warnings (the script still ran; each is mentioned once in a chat):\n")
      expect(result).to include("- line 1: Metrics/MethodLength")
      expect(result).to match(/- line 2: Style\/StringLiterals: .* \(also lines 3, 4, .*12, 15\)/)
      expect(result).to include("stdout:\n```\nline\n", "stderr:\n```\ndone\n```")
      expect(Script.last.source_run).to eq(Script.last.source)
    end

    it "runs what the linter used to reject" do
      result = call("execute_ruby", {"code" => %(puts eval("1 + 1"))})
      expect(result).to start_with("Exit status 0, in ")
      expect(result).to include("Style/EvalWithLocation", "stdout:\n```\n2\n```")
    end

    it "rejects a script with syntax errors" do
      expect(call("execute_ruby", {"code" => "def ("})).to start_with("The script wasn't run, because of syntax errors:\n- line 1")
    end

    it "mentions each kind of warning once in a chat" do
      context = Rbbot::Context.new(host: hosts(:local), directory:, chat: Struct.new(:id, :project).new(4242, nil))
      context.resident = false
      allow(context).to receive(:skills).and_return(no_skills)
      first = described_class.call("execute_ruby", {"code" => "puts 'a'"}, context)
      second = described_class.call("execute_ruby", {"code" => "puts 'b'\nputs 1 , 2"}, context)
      elsewhere = call("execute_ruby", {"code" => "puts 'c'"})

      expect(first).to include("Style/StringLiterals")
      expect(second).not_to include("Style/StringLiterals")
      expect(second).to include("Layout/SpaceBeforeComma")
      expect(elsewhere).to include("Style/StringLiterals")
    end

    describe "by lint mode" do
      def context_in(mode)
        Rbbot::Context.new(host: hosts(:local), directory:, lint_mode: mode).tap do |context|
          allow(context).to receive(:skills).and_return(no_skills)
        end
      end

      def description(mode) = described_class.all.find { it.name == "execute_ruby" }.description(context_in(mode))

      it "describes linting as the mode does" do
        expect(description("informational")).to include("any lint issues are returned with the output")
        expect(description("blocking")).to include("the script isn't run, and they come back for you to fix")
        expect(description("disabled")).not_to match(/lint|standard/i)
      end

      it "rejects a script with offenses when blocking, without running it, but runs one with only advice" do
        context = context_in("blocking")
        result = described_class.call("execute_ruby", {"code" => "puts 'hi'"}, context)
        expect(result).to start_with("The script wasn't run, because of the linter's offenses. Fix them, and send it again:\n- line 1: Style/StringLiterals")
        expect(Script.last).to have_attributes(status: "rejected", stdout: nil)

        body = (1..11).map { %(  puts "line") }.join("\n")
        result = described_class.call("execute_ruby", {"code" => "def long\n#{body}\nend\nlong"}, context)
        expect(result).to start_with("Exit status 0, in ")
        expect(result).to include("Metrics/MethodLength")
      end

      it "runs a script with offenses when disabled, without a word about them, but still rejects a syntax error" do
        context = context_in("disabled")
        result = described_class.call("execute_ruby", {"code" => "puts 'hi'"}, context)
        expect(result).to start_with("Exit status 0, in ")
        expect(result).not_to include("Lint", "Style/")
        expect(Script.last.lint_result).to have_attributes(mode: "disabled", offenses: [])
        expect(described_class.call("execute_ruby", {"code" => "def ("}, context)).to start_with("The script wasn't run, because of syntax errors:")
      end
    end

    it "cuts long output down for the model, keeping it all in the record" do
      result = call("execute_ruby", {"code" => %(puts "x" * 50_000)})
      expect(result.length).to be < 25_000
      expect(result).to include("characters cut")
      expect(Script.last.stdout.length).to eq(50_001)
    end
  end

  describe "read_file" do
    before { File.write(File.join(directory, "notes.txt"), (1..5).map { |n| "line #{n}" }.join("\n")) }

    it "numbers the lines" do
      expect(call("read_file", {"path" => "notes.txt"})).to eq((1..5).map { |n| format("%6d\tline %d\n", n, n) }.join)
    end

    it "reads a range" do
      expect(call("read_file", {"path" => "notes.txt", "offset" => 2, "limit" => 2})).to eq(
        "     2\tline 2\n     3\tline 3\n[… more lines follow; read on from offset 4]\n"
      )
    end

    it "says when the file isn't there" do
      expect(call("read_file", {"path" => "missing.txt"})).to start_with("Error: No such file or directory")
    end

    it "won't read a binary file" do
      File.binwrite(File.join(directory, "data.bin"), "\x00\x01\x02 not text".b)
      expect(call("read_file", {"path" => "data.bin"})).to eq("Error: data.bin is a binary file, not text, so it can't be shown")
    end

    describe "an image" do
      # Enough of each format for its type and size, which is all read_file
      # reads of it
      def png(width, height) = "\x89PNG\r\n\x1A\n\x00\x00\x00\rIHDR".b + [width, height].pack("NN") + "\x08\x02\x00\x00\x00 pixels".b
      def gif(width, height) = "GIF89a".b + [width, height].pack("vv") + "\x00 pixels".b

      # Its frame after an EXIF segment, as a camera's has
      def jpeg(width, height)
        exif = "Exif\x00\x00".b + ("\xFF\xC0".b * 100)
        "\xFF\xD8".b + "\xFF\xE1".b + [exif.bytesize + 2].pack("n") + exif +
          "\xFF\xC0".b + [17, 8, height, width, 3].pack("nCnnC") + "\x01\x22\x00".b * 3 + "\xFF\xDA pixels".b
      end

      def webp(chunk, header)
        body = "WEBP".b + chunk + [header.bytesize].pack("V") + header
        "RIFF".b + [body.bytesize].pack("V") + body
      end

      def write(name, bytes) = File.binwrite(File.join(directory, name), bytes)

      context "in a chat whose model can be shown one" do
        before { context.images = true }

        it "comes back as the image, with its type and size" do
          write("shot.png", png(1100, 700))
          image = call("read_file", {"path" => "shot.png"})
          expect(image).to be_a(Rbbot::Image).and have_attributes(path: "shot.png", media_type: "image/png", bytes: 36, width: 1100, height: 700)
          expect(image.data.unpack1("m0")).to eq(png(1100, 700))
          expect(image.to_s).to eq("Image: shot.png (PNG, 1100×700, 36 Bytes)")
        end

        it "keeps only its line about it in the script's record, not its base64" do
          write("shot.png", png(1100, 700))
          call("read_file", {"path" => "shot.png"})
          expect(Script.last).to have_attributes(tool: "read_file", status: "ran", stdout: "IMAGE image/png 36 1100 700 [its base64 isn't kept]")
        end

        it "reads the size of each kind" do
          {
            "a.png" => png(640, 480), "b.gif" => gif(320, 200), "c.jpg" => jpeg(4032, 3024),
            "d.webp" => webp("VP8 ", "\x00\x00\x00\x9D\x01\x2A".b + [800 | 0x4000, 600].pack("vv")),
            "e.webp" => webp("VP8L", "\x2F".b + [(300 - 1) | ((150 - 1) << 14)].pack("V")),
            "f.webp" => webp("VP8X", "\x00\x00\x00\x00".b + [1920 - 1].pack("V").byteslice(0, 3) + [1080 - 1].pack("V").byteslice(0, 3))
          }.each { |name, bytes| write(name, bytes) }
          sizes = %w[a.png b.gif c.jpg d.webp e.webp f.webp].map { |name| call("read_file", {"path" => name}).then { |image| [image.media_type, image.width, image.height] } }
          expect(sizes).to eq([["image/png", 640, 480], ["image/gif", 320, 200], ["image/jpeg", 4032, 3024],
            ["image/webp", 800, 600], ["image/webp", 300, 150], ["image/webp", 1920, 1080]])
        end

        it "won't show one that's too big, or too wide, or cut short" do
          write("big.png", png(100, 100) + "x".b * 200)
          write("wide.png", png(9000, 100))
          write("cut.png", "\x89PNG\r\n\x1A\n\x00\x00".b)
          stub_const("Rbbot::Tools::ReadFile::IMAGE_LIMIT", 100)
          expect(call("read_file", {"path" => "big.png"})).to eq(
            "Error: big.png is a 0.0 MB image, over the 0.0 MB that can be shown. Make a smaller copy of it (scaled down, or as a JPEG), and read that."
          )
          expect(call("read_file", {"path" => "wide.png"})).to start_with("Error: wide.png is 9000×100, and an image a model's shown can be 8000 pixels a side at most.")
          expect(call("read_file", {"path" => "cut.png"})).to eq("Error: cut.png doesn't look like a whole PNG image")
        end

        it "says so in the tool's description" do
          expect(Rbbot::Tools.find("read_file", context).description(context)).to include("An image (PNG, JPEG, GIF or WebP, up to 3 MB) comes back as the image itself")
        end
      end

      it "is refused in a chat whose model can't be shown one" do
        write("shot.png", png(1100, 700))
        expect(call("read_file", {"path" => "shot.png"})).to eq("Error: shot.png is an image, which this chat's model can't be shown")
        expect(Rbbot::Tools.find("read_file", context).description(context)).to include("It can't read binary files, such as images.")
      end
    end

    it "runs as a recorded script" do
      call("read_file", {"path" => "notes.txt"})
      expect(Script.last).to have_attributes(tool: "read_file", status: "ran", directory:)
    end
  end

  describe "edit_file" do
    let(:path) { File.join(directory, "app.rb") }

    before { File.write(path, "a = 1\nb = 2\nb = 2\n") }

    it "replaces a string that occurs once, returning the diff" do
      result = call("edit_file", {"path" => "app.rb", "old_string" => "a = 1", "new_string" => "a = 10"})
      expect(result).to include("-a = 1\n+a = 10\n")
      expect(File.read(path)).to eq("a = 10\nb = 2\nb = 2\n")
    end

    it "says the host printed no result, not that the arguments are wrong, when it can't find one" do
      allow_any_instance_of(Rbbot::HostCall).to receive(:output).and_return(nil)
      result = call("edit_file", {"path" => "app.rb", "old_string" => "a = 1", "new_string" => "a = 10"})
      expect(result).to start_with("Error: the host's script printed no result, only: ")
      expect(File.read(path)).to start_with("a = 1\n")
    end

    it "refuses a string that's missing or occurs more than once" do
      expect(call("edit_file", {"path" => "app.rb", "old_string" => "c = 3", "new_string" => ""})).to include("isn't in the file")
      expect(call("edit_file", {"path" => "app.rb", "old_string" => "b = 2", "new_string" => ""})).to include("more than once")
      expect(File.read(path)).to eq("a = 1\nb = 2\nb = 2\n")
    end

    it "creates a file, and its directory, but won't overwrite one" do
      expect(call("edit_file", {"path" => "lib/new.rb", "new_string" => "puts 1\n"})).to include("+puts 1")
      expect(File.read(File.join(directory, "lib/new.rb"))).to eq("puts 1\n")
      expect(call("edit_file", {"path" => "app.rb", "new_string" => "x"})).to include("the file exists")
    end

    it "asks for approval with the diff, and leaves the file alone when declined" do
      context.approver = ->(kind, payload, _) {
        expect(kind).to eq(:edit)
        expect(payload[:diff]).to include("+a = 10")
        Rbbot::Approval.reject("Wrong value")
      }
      expect(call("edit_file", {"path" => "app.rb", "old_string" => "a = 1", "new_string" => "a = 10"})).to eq("The edit wasn't made: Wrong value.")
      expect(File.read(path)).to start_with("a = 1\n")
    end

    it "won't write a file that changed after it was read" do
      context.approver = ->(*) {
        File.write(path, "changed\n")
        Rbbot::Approval.approve
      }
      expect(call("edit_file", {"path" => "app.rb", "old_string" => "a = 1", "new_string" => "a = 10"})).to include("changed since it was read")
      expect(File.read(path)).to eq("changed\n")
    end
  end

  describe "search_history" do
    let(:project) { hosts(:local).projects.create!(key: "app", directory:) }
    let(:other) { hosts(:local).projects.create!(key: "other", directory: "/src/other") }
    let(:chat) { project.chats.create!(title: "Fix the widget", slug: "fix-the-widget", environment: {"time" => "2026-12-29T13:00:00-06:00"}) }
    let(:context) { Rbbot::Context.new(host: hosts(:local), directory:, chat:) }

    def say(chat, content, role: "user", **attributes) = chat.messages.create!(role:, content:, **attributes)

    it "searches this project's chats by default, other projects' or every one's when asked, and named chats anywhere" do
      mine = say(chat, "the frobnicator is broken", created_at: Time.utc(2026, 12, 29, 18, 30))
      theirs = say(other.chats.create!(slug: "elsewhere"), "a frobnicator elsewhere")

      result = call("search_history", {"query" => "frob"})
      expect(result).to eq("[message:#{mine.id}] user message, chat #{chat.id} (fix-the-widget), 2026-12-29 12:30 -06:00:\nthe **frobnicator** is broken")
      expect(call("search_history", {"query" => "frob", "projects" => ["other"]})).to start_with("[message:#{theirs.id}] user message, chat #{theirs.chat_id} (elsewhere), project other,")
      expect(call("search_history", {"query" => "frob", "projects" => ["all"]}).scan(/^\[message:(\d+)\]/).flatten.map(&:to_i)).to contain_exactly(mine.id, theirs.id)
      expect(call("search_history", {"query" => "frob", "chats" => ["elsewhere"]})).to start_with("[message:#{theirs.id}]")
      expect(call("search_history", {"query" => "frob", "chats" => ["current"]})).to start_with("[message:#{mine.id}]")
      expect(call("search_history", {"query" => "nothing"})).to eq(%(Nothing matches in this project's chats; projects: ["all"] searches every project's.))
    end

    it "narrows by kinds and by dates, at the chat's offset" do
      said = say(chat, "the gizmo", role: "assistant", thinking: "a gizmo?", created_at: Time.utc(2026, 12, 29, 3))
      say(chat, "the gizmo again", created_at: Time.utc(2026, 12, 30, 3))
      expect(call("search_history", {"query" => "gizmo", "kinds" => ["thinking"]})).to start_with("[thinking:#{said.id}] the model's thinking,")
      # 03:00 UTC on the 29th is the evening of the 28th at -06:00
      expect(call("search_history", {"query" => "gizmo", "kinds" => ["message"], "until" => "2026-12-28"})).to start_with("[message:#{said.id}]")
      expect(call("search_history", {"query" => "gizmo", "kinds" => ["message"], "since" => "2026-12-29T00:00"})).not_to include("message:#{said.id}")
    end

    it "reads an entry whole by its id" do
      message = say(chat, "Run it", role: "assistant")
      call = message.tool_calls.create!(call_id: "c1", name: "web_search", arguments: {"query" => "zebras"}, result: "Zebras are striped")
      script = Script.create!(tool: "execute_ruby", status: "ran", source: %(puts "hi"), stdout: "hi\n", exit_status: 0, host_name: "local", directory:, chat:)

      expect(call("search_history", {"id" => "script:#{script.id}"})).to eq(<<~TEXT.chomp)
        [script:#{script.id}] script on local in #{directory}, exit 0, chat #{chat.id} (fix-the-widget), #{script.created_at.getlocal("-06:00").strftime("%Y-%m-%d %H:%M")} -06:00:
        ```ruby
        puts "hi"
        ```
        Output:
        ```
        hi
        ```
      TEXT
      expect(call("search_history", {"id" => "tool:#{call.id}"})).to include("web_search call", %("query": "zebras"), "Result:\n```\nZebras are striped\n```")
      expect(call("search_history", {"id" => "message:#{message.id}"})).to end_with(":\nRun it")
      expect(call("search_history", {"id" => "thinking:#{message.id}"})).to start_with("Error: there's no thinking:#{message.id}.")
      expect(call("search_history", {"id" => "812"})).to start_with("Error: there's no 812.")
    end

    it "pages through a chat in order, from offset" do
      stub_const("Rbbot::Tools::SearchHistory::PAGE", 150)
      first = say(chat, "First question", thinking: nil)
      answer = say(chat, "First answer", role: "assistant", thinking: "Let me think")
      run = answer.tool_calls.create!(call_id: "c1", name: "execute_ruby", arguments: {"code" => "puts 1"})
      script = Script.create!(tool: "execute_ruby", status: "ran", source: "puts 1", stdout: "1\n", exit_status: 0, host_name: "local", directory:, chat:, tool_call: run)
      say(chat, "Second question")

      page = call("search_history", {"chat" => "fix-the-widget"})
      expect(page).to start_with(%(Chat #{chat.id} (fix-the-widget), "Fix the widget", in project app: entries 1–2 of 5.))
      expect(page).to include("1. [message:#{first.id}] user message, ", "2. [thinking:#{answer.id}] the model's thinking, ")
      expect(page).to end_with("Entries 3–5 are next: offset 3.")

      rest = call("search_history", {"chat" => chat.id.to_s, "offset" => 4})
      expect(rest).to include("4. [script:#{script.id}] script on local", "```ruby\nputs 1\n```")
      expect(call("search_history", {"chat" => "current", "offset" => 5})).to end_with("That's the end of the chat.")
      expect(call("search_history", {"chat" => "current", "kinds" => ["thinking"]})).to include("entries 1–1 of 1.")
      expect(call("search_history", {"chat" => "current", "offset" => 9})).to eq("Error: chat #{chat.id} has 5 entries, so there's none at offset 9.")
    end

    it "says what's wrong with a call" do
      expect(call("search_history", {})).to eq("Error: give a query, an entry's id, or a chat to read.")
      expect(call("search_history", {"query" => "x", "kinds" => ["nope"]})).to start_with(%(Error: there's no kind "nope"))
      expect(call("search_history", {"query" => "x", "since" => "yesterday"})).to start_with("Error: since isn't a date or time")
      expect(call("search_history", {"query" => "x", "chats" => ["nope"]})).to eq(%(Error: there's no chat "nope".))
      expect(call("search_history", {"query" => "x", "projects" => ["nope"]})).to eq(%(Error: there's no project named "nope".))
    end
  end

  describe "wait" do
    let(:project) { hosts(:local).projects.create!(key: "app", directory:) }
    let(:chat) { project.chats.create! }
    let(:context) { Rbbot::Context.new(host: hosts(:local), directory:, chat:) }

    it "isn't offered without a chat to wake, and execute_ruby points to it where it is" do
      no_chat = Rbbot::Context.new(host: hosts(:local), directory:)
      allow(no_chat).to receive(:skills).and_return(no_skills)
      expect(described_class.available(no_chat).map(&:name)).not_to include("wait")
      expect(Rbbot::Tools::ExecuteRuby.new.description(no_chat)).not_to include("wait")
      expect(Rbbot::Tools::ExecuteRuby.new.description(context)).to include("Don't sleep or poll in a script to wait longer than a minute or so: use wait.")
    end

    it "sets the chat's wait, and tells the model to end its turn" do
      result = call("wait", {"minutes" => 90, "note" => "Merge PR 13 if CI's green"})
      wait = chat.pending_wait
      expect(wait).to have_attributes(note: "Merge PR 13 if CI's green", condition: nil)
      expect(wait.wake_at).to be_within(5.seconds).of(90.minutes.from_now)
      expect(result).to start_with("Waiting until #{wait.clock(wait.wake_at)}, about 2 hours from now.")
      expect(result).to include("End your turn now")
    end

    it "waits up to a year" do
      expect(call("wait", {"minutes" => 525_600, "note" => "Renew the certificate"})).to include(", about 1 year from now.")
      expect(chat.pending_wait.wake_at).to be_within(5.seconds).of(365.days.from_now)
    end

    it "replaces the chat's wait, and cancels it" do
      call("wait", {"minutes" => 10, "note" => "first"})
      call("wait", {"minutes" => 600, "note" => "second"})
      expect(chat.waits.pluck(:note, :status)).to eq([%w[first replaced], %w[second waiting]])
      expect(call("wait", {"cancel" => true})).to include("is cancelled, so it won't wake you")
      expect(chat.pending_wait).to be_nil
      expect(call("wait", {"cancel" => true})).to eq("There's no wait to cancel.")
    end

    it "turns away a wait without a note, or too long or short" do
      expect(call("wait", {"note" => "x"})).to eq("Error: give minutes, how long to wait at most.")
      expect(call("wait", {"minutes" => 0, "note" => "x"})).to start_with("Error: minutes must be more than 0, and at most 525600 (a year)")
      expect(call("wait", {"minutes" => 525_601, "note" => "x"})).to start_with("Error: minutes must be more than 0")
      expect(call("wait", {"minutes" => 5, "note" => " "})).to start_with("Error: give a note")
      expect(chat.waits).to be_empty
    end

    it "checks until once first, waiting while it's not true, and recording that check" do
      result = call("wait", {"minutes" => 30, "note" => "Deploy", "until" => %(puts "2 pending"; false), "every" => 30})
      expect(result).to include("or sooner, once `until` is true (checked every 30s)")
      expect(chat.pending_wait).to have_attributes(condition: %(puts "2 pending"; false), check_every: 30)
      expect(Script.last).to have_attributes(tool: "wait", status: "ran", exit_status: ChatWait::NOT_YET, stdout: "2 pending\n")
    end

    it "checks until as plain Ruby, without rbbot's extensions" do
      call("wait", {"minutes" => 30, "note" => "x", "until" => "p defined?(greet); false"})
      expect(Script.last).to have_attributes(tool: "wait", stdout: "nil\n", stderr: "")
      expect(ChatWait.run_check(hosts(:local), directory, "p defined?(greet); false")).to have_attributes(met: false, error: nil, output: "nil")
    end

    it "doesn't wait for what's already true, or a check that fails or doesn't parse" do
      expect(call("wait", {"minutes" => 30, "note" => "x", "until" => %(puts "all green"; true)}))
        .to eq("`until` is already true, so the wait wasn't set: carry on now.\n\nIts output:\n```\nall green\n```")
      expect(call("wait", {"minutes" => 30, "note" => "x", "until" => %(raise "gh isn't signed in")}))
        .to start_with("Error: checking `until` failed (it exited 1), so the wait wasn't set.").and include("gh isn't signed in")
      expect(call("wait", {"minutes" => 30, "note" => "x", "until" => "def ("})).to start_with("The wait wasn't set, because `until` has errors:\n- line 1")
      expect(chat.waits).to be_empty
    end

    it "asks to approve until, saying how long and how often, and doesn't wait when it's declined" do
      asked = nil
      context.approver = ->(kind, payload, _context) {
        asked = [kind, payload]
        Rbbot::Approval.reject("Not that command")
      }
      expect(call("wait", {"minutes" => 120, "note" => "x", "until" => "false"})).to eq("The wait wasn't set: Not that command.")
      expect(asked).to eq([:wait, {summary: "Wait up to about 2 hours, checking this every 60s, and wake the model once it's true", source: "false"}])
      expect(Rbbot::RubyLlmTool.question(*asked)).to eq("Wait up to about 2 hours, checking this every 60s, and wake the model once it's true?\n\n```ruby\nfalse\n```")
      expect(chat.waits).to be_empty
    end
  end
end
