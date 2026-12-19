require "rails_helper"

RSpec.describe Rbbot::Lint do
  it "warns about style without correcting it" do
    result = described_class.check("x = 'hi'\nputs x , 1\n")
    expect(result).to be_ok
    expect(result).not_to be_changed
    expect(result.corrected).to eq(result.source)
    expect(result.diff).to eq("")
    expect(result.warnings.map(&:cop)).to eq(["Style/StringLiterals", "Layout/SpaceBeforeComma"])
    expect(result.warnings.first.to_s).to start_with("line 1: Style/StringLiterals: ")
  end

  it "leaves standard code alone" do
    result = described_class.check(%(puts "hi"\n))
    expect(result).to be_ok
    expect(result.warnings).to be_empty
  end

  it "only warns about what autocorrect couldn't fix before, rather than rejecting" do
    result = described_class.check(%(puts 1\neval("1")\n))
    expect(result).to be_ok
    expect(result.errors).to be_empty
    expect(result.offenses.map(&:cop)).to eq(["Style/EvalWithLocation"])
  end

  it "rejects offenses when blocking, but not advice" do
    result = described_class.check("puts 'hi'\n", mode: "blocking")
    expect(result).not_to be_ok
    expect(result).to be_blocked
    expect(result.errors).to eq(["line 1: Style/StringLiterals: Prefer double-quoted strings unless you need single quotes to avoid extra backslashes for escaping."])
    expect(result.warnings).to be_empty

    body = (1..12).map { |n| "  puts #{n}" }.join("\n")
    advised = described_class.check("def long\n#{body}\nend\nlong\n", mode: "blocking")
    expect(advised).to be_ok
    expect(advised.warnings.map(&:cop)).to eq(["Metrics/MethodLength"])
  end

  it "only checks the syntax when disabled" do
    expect(described_class.check("puts 'hi'\n", mode: "disabled")).to have_attributes(ok?: true, offenses: [], advice: [], mode: "disabled")
    expect(described_class.check("def (\n", mode: "disabled")).not_to be_ok
  end

  it "refuses a mode it doesn't know" do
    expect { described_class.check("puts 1\n", mode: "strict") }.to raise_error(ArgumentError)
  end

  it "reads a record from before modes as informational" do
    result = described_class::Result.from_h(described_class.check("puts 'hi'\n").to_h.except(:mode))
    expect(result).to have_attributes(mode: "informational", ok?: true)
    expect(result.warnings.map(&:cop)).to eq(["Style/StringLiterals"])
  end

  it "doesn't warn about values left for later scripts" do
    result = described_class.check(%(users = [1, 2]\n$cache = {}\n1 + 1\nputs "x"\n))
    expect(result.warnings).to be_empty
  end

  it "rejects syntax errors, with their line and column, without linting" do
    result = described_class.check("def a(\nputs 1\n")
    expect(result).not_to be_ok
    expect(result.syntax_errors).to be_present
    expect(result.syntax_errors.first.line).to be >= 1
    expect(result.errors.first).to match(/\Aline \d+, column \d+: /)
    expect(result.corrected).to eq(result.source)
  end

  it "gives Metrics as advice, among the warnings" do
    body = (1..12).map { |n| "  puts #{n}" }.join("\n")
    result = described_class.check("def long\n#{body}\nend\nlong\n")
    expect(result).to be_ok
    expect(result.advice.map(&:cop)).to eq(["Metrics/MethodLength"])
    expect(result.warnings.map(&:cop)).to eq(["Metrics/MethodLength"])
  end

  it "reads back a record from when it autocorrected and rejected" do
    old = {"source" => "puts 'x'\neval('1')\n", "corrected" => %(puts "x"\neval("1")\n), "syntax_errors" => [],
           "offenses" => [{"cop" => "Style/EvalWithLocation", "line" => 2, "column" => 1, "message" => "Pass a binding"}],
           "advice" => [], "duration" => 0.01}
    result = Rbbot::Lint::Result.from_h(old)
    expect(result).to be_changed
    expect(result.diff).to include(%(+puts "x"))
    expect(result.warnings.map(&:cop)).to eq(["Style/EvalWithLocation"])
  end

  it "round-trips through a record's JSON" do
    result = described_class.check(%(puts 1\neval("1")\n))
    expect(Rbbot::Lint::Result.from_h(JSON.parse(result.to_h.to_json))).to eq(result)
  end

  it "takes milliseconds once warm" do
    described_class.warm
    expect(described_class.check(%(puts "hi"\n)).duration).to be < 0.25
  end
end
