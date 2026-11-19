# Cancels a message I've queued while the model was replying, if it
# hasn't been sent already
class QueuedMessagesController < ApplicationController
  include ChatScoped

  before_action :find_chat

  def destroy
    @chat.queued_messages.find_by(id: params[:id])&.destroy!
    done
  end
end
