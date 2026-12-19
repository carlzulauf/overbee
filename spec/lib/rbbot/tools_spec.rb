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
      expect(described_class.all.map(&:name)).to eq(%w[activate_skill edit_file execute_ruby list_attachments read_attachment read_file search_scripts upload_attachment])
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

  describe "search_scripts" do
    it "finds earlier scripts, and shows one whole" do
      call("execute_ruby", {"code" => %(puts "searchable needle")})
      result = call("search_scripts", {"query" => "needle"})
      expect(result).to match(/\AScript \d+, on local in #{directory}, .*, exit 0:\n.*\*\*needle\*\*/)
      id = result[/\AScript (\d+)/, 1]
      expect(call("search_scripts", {"id" => id.to_i})).to include(%(```ruby\nputs "searchable needle"\n```))
    end

    it "leaves out overbee's own scripts" do
      call("read_file", {"path" => "nothing-findable"})
      expect(call("search_scripts", {"query" => "findable"})).to eq("No scripts match.")
    end
  end
end
