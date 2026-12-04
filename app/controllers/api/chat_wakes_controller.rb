module Api
  # A message to a chat from bin/deploy_from_chat, once its deploy's done,
  # which starts the model's reply as one of mine does: the model ended its
  # turn so overbee could restart under it, and this is its next. It's let
  # in by a token for that chat alone, good for minutes, which only this
  # overbee can make (Chat's :wake token, made by `bin/rails chat:wake` on
  # its machine), rather than by a CliToken.
  class ChatWakesController < BaseController
    skip_before_action :authenticate!

    def create
      chat = Chat.find_by_token_for(:wake, params.require(:token).to_s) or
        raise Error.new("That wake token isn't good, or it's expired.", :unauthorized)
      content = params.require(:content).to_s.strip
      raise Error, "Write a message first." if content.empty?
      raise Error.new("This chat is archived.", :conflict) if chat.archived?
      raise Error, "This chat's model (#{chat.llm_model_name}) can't be picked any more." unless chat.usable_model

      Rails.logger.info "[overbee] chat #{chat.id} (#{chat.slug}) woken by bin/deploy_from_chat"
      if chat.status == "generating"
        queued = chat.queue!(content)
        render json: {queued_message: ChatPayload.queued_message(queued), chat: ChatPayload.chat(chat.reload)}, status: :accepted
      else
        message = chat.ask!(content)
        render json: {message: ChatPayload.message(message), chat: ChatPayload.chat(chat.reload)}, status: :created
      end
    end
  end
end
