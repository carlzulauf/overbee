module Api
  # My next message in a chat, which starts the model's reply, as the web's
  # does. One sent while a call waits on me rejects it, and one sent while
  # the model's replying is queued until the model can take it (see
  # Chat#queue!). /compact compacts the chat, once the model's done.
  class MessagesController < BaseController
    before_action :find_chat

    def create
      content = params.require(:content).to_s.strip
      raise Error, "Write a message first." if content.empty?
      raise Error.new("This chat is archived.", :conflict) if @chat.archived?
      raise Error, "This chat's model (#{@chat.llm_model_name}) can't be picked any more. Pick another with --model." unless @chat.usable_model
      require_enabled_host!

      if @chat.draft?
        raise Error.new("This chat is a draft: start it on its page first.", :conflict) if Compaction.command(content)
        queued = @chat.add_to_draft!(content)
        render json: {queued_message: ChatPayload.queued_message(queued), chat: ChatPayload.chat(@chat.reload)}, status: :accepted
      elsif (instructions = Compaction.command(content))
        compaction = @chat.compact!(instructions)
        render json: {message: ChatPayload.message(compaction), chat: ChatPayload.chat(@chat.reload)}, status: :created
      elsif @chat.status == "generating"
        queued = @chat.queue!(content)
        render json: {queued_message: ChatPayload.queued_message(queued), chat: ChatPayload.chat(@chat.reload)}, status: :accepted
      else
        message = @chat.ask!(content)
        render json: {message: ChatPayload.message(message), chat: ChatPayload.chat(@chat.reload)}, status: :created
      end
    end
  end
end
