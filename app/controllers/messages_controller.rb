# My next message in a chat, which starts the model's reply, or, while the
# model's replying, is queued until the model can take it (see Chat#queue!)
class MessagesController < ApplicationController
  include ChatScoped

  before_action :find_chat

  def create
    content = params[:content].to_s.strip
    return redirect_to_chat(alert: "Write a message first") if content.empty?
    return redirect_to_chat(alert: "This chat is archived") if @chat.archived?
    return redirect_to_chat(alert: "Pick another model for this chat") unless @chat.usable_model

    (@chat.status == "generating") ? @chat.queue!(content) : @chat.ask!(content)
    done
  end
end
