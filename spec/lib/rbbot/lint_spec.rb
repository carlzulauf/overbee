require "rails_helper"

RSpec.describe Rbbot::Lint do
  it "autocorrects style and shows what changed" do
    result = described_class.check("x = 'hi'\nputs x , 1\n")
    expect(result).to be_ok
    expect(result).to be_changed
    expect(result.corrected).to eq(%(x = "hi"\nputs x, 1\n))
    expect(result.diff).to include(%(-x = 'hi'), %(+x = "hi"))
  end

  it "leaves standard code alone" do
    result = described_class.check(%(puts "hi"\n))
    expect(result).to be_ok
    expect(result).not_to be_changed
    expect(result.diff).to eq("")
  end

  it "rejects what autocorrect can't fix, with the cop and line" do
    result = described_class.check(%(puts 1\neval("1")\n))
    expect(result).not_to be_ok
    expect(result.offenses.map(&:cop)).to eq(["Style/EvalWithLocation"])
    expect(result.errors.first).to start_with("line 2: Style/EvalWithLocation: Pass a binding")
  end

  it "reports syntax errors with their line and column, without linting" do
    result = described_class.check("def a(\nputs 1\n")
    expect(result).not_to be_ok
    expect(result.syntax_errors).to be_present
    expect(result.syntax_errors.first.line).to be >= 1
    expect(result.errors.first).to match(/\Aline \d+, column \d+: /)
    expect(result.corrected).to eq(result.source)
  end

  it "gives Metrics as advice, which doesn't reject" do
    body = (1..12).map { |n| "  puts #{n}" }.join("\n")
    result = described_class.check("def long\n#{body}\nend\nlong\n")
    expect(result).to be_ok
    expect(result.advice.map(&:cop)).to eq(["Metrics/MethodLength"])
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
