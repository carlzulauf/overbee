# The wait the model's set (see ChatWait), from the chat page: woken now,
# which sends the model its note as though it were over, or cancelled
class ChatWaitsController < ApplicationController
  include ChatScoped

  before_action :find_chat
  before_action :find_wait

  def wake
    @wait.wake!("now")
    done
  end

  def destroy
    @wait.cancel!
    done
  end

  private

  def find_wait
    @wait = @chat.waits.find_by(id: params[:id]) or head(:not_found)
  end
end
