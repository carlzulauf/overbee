module Api
  # My next message in a chat, which starts the model's reply, as the web's
  # does. One sent while a call waits on me rejects it.
  class MessagesController < BaseController
    before_action :find_chat

    def create
      content = params.require(:content).to_s.strip
      raise Error, "Write a message first." if content.empty?
      raise Error.new("This chat is archived.", :conflict) if @chat.archived?
      raise Error.new("Wait for the reply, or stop it.", :conflict) if @chat.status == "generating"
      raise Error, "This chat's model (#{@chat.llm_model_name}) can't be picked any more. Pick another with --model." unless @chat.usable_model
      require_enabled_host!

      message = @chat.ask!(content)
      render json: { message: ChatPayload.message(message), chat: ChatPayload.chat(@chat.reload) }, status: :created
    end
  end
end
