# A chat's earlier messages, which its page loads as I scroll up, and my
# next message in it, which starts the model's reply, or, while the
# model's replying, is queued until the model can take it (see Chat#queue!).
# /compact compacts the chat instead, once the model's done. A draft's
# waits in it, unsent, until it's started (see Chat#add_to_draft!).
class MessagesController < ApplicationController
  include ChatScoped
  include KeepsChatInput

  before_action :find_chat

  # The messages before another (before), which the chat's page puts above
  # those it shows as I scroll up to them (see ChatHistory)
  def index
    render partial: "chats/history", locals: {history: ChatHistory.new(@chat, before: params.require(:before))}
  end

  def create
    content = params[:content].to_s.strip
    keep_input(params[:content], @chat)
    return redirect_to_chat(alert: "Write a message first") if content.empty?
    return redirect_to_chat(alert: "This chat is archived") if @chat.archived?
    return redirect_to_chat(alert: "Pick another model for this chat") unless @chat.usable_model

    if @chat.draft?
      return redirect_to_chat(alert: "Start the draft first") if Compaction.command(content)
      @chat.add_to_draft!(content)
    elsif (instructions = Compaction.command(content))
      @chat.compact!(instructions)
    elsif @chat.status == "generating"
      @chat.queue!(content)
    else
      @chat.ask!(content)
    end
    clear_input(@chat)
    done
  rescue Chat::CompactionError => e
    redirect_to_chat(alert: e.message)
  end
end
