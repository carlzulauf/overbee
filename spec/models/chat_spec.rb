require "rails_helper"

RSpec.describe Chat do
  let(:project) { hosts(:local).projects.create!(key: "app", directory: "/src/app") }
  let(:server) { ModelServer.new(name: "frix", base_url: "http://frix:11434/v1", kind: "ollama").tap { |server| server.save!(validate: false) } }
  let(:model) { server.llm_models.create!(model_id: "qwen3:30b", enabled: true) }

  def new_chat(**attributes)
    project.chats.create!(llm_model: model, **attributes)
  end

  it "keeps its model's name, and keeps going when the model's server is deleted" do
    chat = new_chat
    expect(chat.llm_model_name).to eq("qwen3:30b")
    expect(chat.usable_model).to eq(model)

    server.destroy
    expect(chat.reload).to have_attributes(llm_model: nil, llm_model_name: "qwen3:30b", usable_model: nil)
  end

  it "can't be used with a model that's disabled" do
    chat = new_chat
    model.update!(enabled: false)
    expect(chat.reload.usable_model).to be_nil
  end

  it "archives and unarchives" do
    chat = new_chat
    chat.archive!
    expect(Chat.archived).to eq([chat])
    chat.unarchive!
    expect(Chat.active).to eq([chat])
  end

  describe ".interrupt_unfinished!" do
    it "marks replies that were going, their last message and running scripts, as interrupted" do
      going = new_chat(status: "generating")
      going.messages.create!(role: "user", content: "Hi")
      cut = going.messages.create!(role: "assistant", content: "Half a")
      waiting = new_chat(status: "waiting")
      script = Script.create!(tool: "execute_ruby", status: "running", source: "sleep", host_name: "local", directory: "/tmp", chat_id: going.id)

      Chat.interrupt_unfinished!
      expect(going.reload.status).to eq("interrupted")
      expect(cut.reload).to be_interrupted
      expect(waiting.reload.status).to eq("waiting")
      expect(script.reload).to have_attributes(status: "stopped", note: "overbee restarted while it ran")
    end

    it "leaves a reply whose tools had all run whole, and closes those that hadn't" do
      going = new_chat(status: "generating")
      done = going.messages.create!(role: "assistant")
      done.tool_calls.create!(call_id: "a", name: "read_file", status: "done", result: "1: x")
      Chat.interrupt_unfinished!
      expect(done.reload).not_to be_interrupted

      going.reload.update!(status: "generating")
      open = going.messages.create!(role: "assistant")
      call = open.tool_calls.create!(call_id: "b", name: "execute_ruby", status: "running")
      Chat.interrupt_unfinished!
      expect(open.reload).to be_interrupted
      expect(call.reload).to have_attributes(status: "stopped", result: "overbee restarted before it finished.")
    end
  end

  describe ".search" do
    it "finds a project's messages, archived chats' too, best first, with a snippet" do
      chat = new_chat
      archived = new_chat(archived_at: Time.current)
      other = hosts(:local).projects.create!(key: "other", directory: "/src/other").chats.create!

      hit = chat.messages.create!(role: "assistant", content: "The frobnicator lives in lib/frob.rb")
      chat.messages.create!(role: "user", content: "Nothing here")
      both = archived.messages.create!(role: "user", content: "frobnicator frobnicator, where?")
      other.messages.create!(role: "user", content: "frobnicator elsewhere")

      results = Chat.search(project, "frob")
      expect(results.map(&:id)).to eq([both.id, hit.id])
      expect(results.last.snippet).to include("**frobnicator**")
      expect(results.last.chat).to eq(chat)
    end

    it "keeps up with edits and deletions, and takes any query" do
      chat = new_chat
      message = chat.messages.create!(role: "assistant", content: "first draft")
      message.update!(content: "final answer")
      expect(Chat.search(project, "draft")).to be_empty
      expect(Chat.search(project, "final").map(&:id)).to eq([message.id])

      message.destroy
      expect(Chat.search(project, "final")).to be_empty
      expect { Chat.search(project, '"unbalanced NEAR(').to_a }.not_to raise_error
      expect(Chat.search(project, " ")).to be_empty
    end
  end
end
