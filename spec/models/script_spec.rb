require "rails_helper"

RSpec.describe Script do
  def script(source, stdout: "", tool: "execute_ruby", **attributes)
    Script.create!(tool:, status: "ran", source:, source_run: source, stdout:, exit_status: 0, host_name: "local", directory: "/tmp", **attributes)
  end

  describe ".search" do
    it "finds scripts by their source and output, best first, with a snippet" do
      git = script(%(system("git", "log", "--oneline")), stdout: "abc123 Fix the frobnicator")
      script(%(puts "nothing here"))
      both = script(%(puts "frobnicator"), stdout: "frobnicator frobnicator")

      results = Script.search("frobnicator")
      expect(results.map(&:id)).to eq([both.id, git.id])
      expect(results.last.snippet).to include("**frobnicator**")
    end

    it "matches words as prefixes, and needs every one" do
      found = script(%(Dir.glob("**/*.rb").each { |path| puts path }))
      script(%(puts "glob"))
      expect(Script.search("glo each").map(&:id)).to eq([found.id])
    end

    it "takes any query, without FTS5's syntax getting in the way" do
      script(%(puts "a-b"))
      expect { Script.search('"unbalanced -not: OR (x* NEAR').to_a }.not_to raise_error
      expect(Script.search("  ")).to be_empty
    end

    it "keeps the index in step with changes" do
      record = script(%(puts "before"))
      record.update!(stdout: "afterwards")
      expect(Script.search("afterwards").map(&:id)).to eq([record.id])
      record.destroy!
      expect(Script.search("before")).to be_empty
    end

    it "chains with other conditions" do
      script(%(puts "shared"), chat_id: 1)
      mine = script(%(puts "shared"), chat_id: 2)
      expect(Script.where(chat_id: 2).search("shared").map(&:id)).to eq([mine.id])
    end
  end

  it "reads its lint result back" do
    lint = Rbbot::Lint.check("x = 'a'\nputs x\n")
    expect(script("puts 1", lint: lint.to_h).reload.lint_result).to eq(lint)
  end
end
