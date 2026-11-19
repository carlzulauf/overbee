module Api
  # Cancels a message I've queued while the model was replying, as the web's
  # × does, unless it's been sent already
  class QueuedMessagesController < BaseController
    before_action :find_chat

    def destroy
      queued = @chat.queued_messages.find_by(id: params[:id]) or raise Error.new("That message has been sent already, or cancelled.", :not_found)
      queued.destroy!
      render json: { queued_message: ChatPayload.queued_message(queued) }
    end
  end
end
