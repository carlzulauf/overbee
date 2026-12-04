# My next message in a chat, which starts the model's reply, or, while the
# model's replying, is queued until the model can take it (see Chat#queue!).
# /compact compacts the chat instead, once the model's done. A draft's
# waits in it, unsent, until it's started (see Chat#add_to_draft!).
class MessagesController < ApplicationController
  include ChatScoped

  before_action :find_chat

  def create
    content = params[:content].to_s.strip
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
    done
  rescue Chat::CompactionError => e
    redirect_to_chat(alert: e.message)
  end
end
