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

  it "cuts a model's pinned to many providers to 80 characters, at a -, keeping zdr and the server's name" do
    providers = %w[baseten cloudflare cohere coreweave crusoe deepinfra digitalocean fireworks inference-net modal]
    slug, with_server = Slug.model_candidates("deepseek/deepseek-v4.1-flash-1017", providers, true, "OpenRouter (Unabridged)")
    expect(slug).to eq("deepseek-v4.1-flash-1017-baseten-cloudflare-cohere-coreweave-crusoe-zdr")
    expect(with_server).to eq("deepseek-v4.1-flash-1017-baseten-cloudflare-cohere-coreweave-zdr-openrouter")
    expect([slug, with_server].map(&:size)).to all(be <= Slug::MAX_LENGTH)
    expect(Slug.model_candidates("x/#{"a" * 100}", [], false, nil)).to eq(["a" * 80])
  end

  it "takes the first candidate that's free, or else numbers the last" do
    taken = %w[a a-frix a-frix-2]
    expect(Slug.unused("a", "a-frix") { taken.include?(it) }).to eq("a-frix-3")
    expect(Slug.unused("b") { taken.include?(it) }).to eq("b")
  end

  it "makes room for the number in a long one" do
    long = "#{"a" * 40}-#{"b" * 39}"
    expect(Slug.unused(long) { it == long }).to eq("#{"a" * 40}-2")
    expect(Slug.unused("c" * 80) { it.start_with?("c") && !it.end_with?("-2") }).to eq("#{"c" * 78}-2")
  end
end
