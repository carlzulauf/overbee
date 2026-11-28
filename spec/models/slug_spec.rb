require "rails_helper"

RSpec.describe Slug do
  it "makes a chat's from its title's first words, up to six of them or 40 characters" do
    expect(Slug.from_title("Lint the pipeline's errors")).to eq("lint-the-pipelines-errors")
    expect(Slug.from_title("Lint the pipelines' errors in CI and fix them")).to eq("lint-the-pipelines-errors-in-ci")
    expect(Slug.from_title("How many Ruby files are in app?")).to eq("how-many-ruby-files-are-in")
    expect(Slug.from_title("Refactor authentication middleware configuration loading")).to eq("refactor-authentication-middleware")
    expect(Slug.from_title("Café   au lait")).to eq("cafe-au-lait")
    expect(Slug.from_title("Supercalifragilisticexpialidocious and antidisestablishment")).to eq("supercalifragilisticexpialidocious-and")
    expect(Slug.from_title("a" * 50)).to eq("a" * 40)
    expect(Slug.from_title("🎉 🎉")).to be_nil
  end

  it "makes a model's from its id after its last /, with its pinned providers and zdr, then with its server's name" do
    expect(Slug.model_candidates("deepseek/deepseek-v4.1-flash", %w[deepinfra together], false, "OpenRouter"))
      .to eq(%w[deepseek-v4.1-flash-deepinfra-together deepseek-v4.1-flash-deepinfra-together-openrouter])
    expect(Slug.model_candidates("qwen3.6:35b", [], false, "frix")).to eq(%w[qwen3.6-35b qwen3.6-35b-frix])
    expect(Slug.model_candidates("openai/gpt-5", [], true, "OpenRouter").first).to eq("gpt-5-zdr")
    expect(Slug.model_candidates("hf.co/unsloth/Qwen3_GGUF:Q4_K_M", [], false, nil)).to eq(%w[qwen3-gguf-q4-k-m])
  end

  it "takes the first candidate that's free, or else numbers the last" do
    taken = %w[a a-frix a-frix-2]
    expect(Slug.unused("a", "a-frix") { taken.include?(it) }).to eq("a-frix-3")
    expect(Slug.unused("b") { taken.include?(it) }).to eq("b")
  end
end
