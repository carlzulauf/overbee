require "rails_helper"

RSpec.describe Rbbot::Tools do
  let(:directory) { Dir.mktmpdir("rbbot") }
  let(:context) { Rbbot::Context.new(host: hosts(:local), directory:) }
  let(:no_skills) { Rbbot::SkillCatalog.new({}, built_in: Pathname(directory).join("none")) }

  before { allow(context).to receive(:skills).and_return(no_skills) }
  after { FileUtils.rm_rf(directory) }

  def call(name, arguments) = described_class.call(name, arguments, context)

  describe "the registry" do
    it "finds every tool in lib/rbbot/tools" do
      expect(described_class.all.map(&:name)).to eq(%w[activate_skill edit_file execute_ruby read_file search_scripts])
    end

    it "leaves activate_skill out when there are no skills" do
      expect(described_class.available(context).map(&:name)).not_to include("activate_skill")
    end

    it "describes each tool as a chat completions function" do
      function = described_class.functions(context).find { |tool| tool[:function][:name] == "execute_ruby" }
      expect(function[:type]).to eq("function")
      expect(function[:function][:description]).to include("argv array")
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
    it "returns the corrected code, advice and output" do
      body = (1..11).map { "  puts 'line'" }.join("\n")
      result = call("execute_ruby", {code: "def long\n#{body}\nend\nlong\nwarn 'done'"}.to_json)
      expect(result).to start_with("Exit status 0, in ")
      expect(result).to include("The linter corrected the script. This is what ran:\n```ruby\ndef long\n  puts \"line\"")
      expect(result).to include("Advice (it didn't stop the script):\n- line 1: Metrics/MethodLength")
      expect(result).to include("stdout:\n```\nline\n", "stderr:\n```\ndone\n```")
    end

    it "says when the linter rejects a script" do
      expect(call("execute_ruby", {"code" => %(eval("1"))})).to start_with("The script wasn't run. The linter found problems")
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
      File.binwrite(File.join(directory, "shot.png"), "\x89PNG\r\n\x1A\n\x00\x00\x00\rIHDR".b)
      expect(call("read_file", {"path" => "shot.png"})).to eq("Error: shot.png is a binary file, not text, so read_file can't show it")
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
