# My next message in a chat, which starts the model's reply
class MessagesController < ApplicationController
  include ChatScoped

  before_action :find_chat

  def create
    content = params[:content].to_s.strip
    return redirect_to_chat(alert: "Write a message first") if content.empty?
    return redirect_to_chat(alert: "This chat is archived") if @chat.archived?
    return redirect_to_chat(alert: "Wait for the reply, or stop it") if @chat.status == "generating"
    return redirect_to_chat(alert: "Pick another model for this chat") unless @chat.usable_model

    @chat.ask!(content)
    redirect_to_chat
  end
end
