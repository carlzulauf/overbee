require "rails_helper"
require "rake"

RSpec.describe "rake chat:summarize" do
  let(:project) { hosts(:local).projects.create!(key: "app", directory: "/src/app") }
  let(:server) { ModelServer.new(name: "frix", base_url: "http://frix:11434/v1", kind: "ollama").tap { |server| server.save!(validate: false) } }
  let(:model) { server.llm_models.create!(model_id: "qwen3:30b", enabled: true, summarizer_model: true) }

  before(:all) { Rails.application.load_tasks unless Rake::Task.task_defined?("chat:summarize") }

  def summarize
    task = Rake::Task["chat:summarize"]
    task.reenable
    expect { task.invoke }.to output.to_stdout
  end

  def chat(title, **attributes)
    project.chats.create!(llm_model: model, title:, **attributes)
  end

  it "writes every active chat's title and slug again, each time it's run, but what's custom" do
    plain = chat("Lint it")
    custom = chat("Mine", title_custom: true, slug: "mine", slug_custom: true)
    archived = chat("Old", archived_at: Time.current)
    titles = ["🧹 Lint the pipelines", "🧽 Lint the pipelines again"]
    allow(ChatTitle).to receive(:generate) { titles.shift }

    summarize
    expect(plain.reload).to have_attributes(title: "🧹 Lint the pipelines", slug: "lint-the-pipelines")
    summarize
    expect(plain.reload).to have_attributes(title: "🧽 Lint the pipelines again", slug: "lint-the-pipelines-again")
    expect(Chat.find_by_slug("lint-the-pipelines")).to eq(plain)
    expect(custom.reload).to have_attributes(title: "Mine", slug: "mine")
    expect(archived.reload.title).to eq("Old")
    expect(ChatTitle).to have_received(:generate).twice
  end
end
