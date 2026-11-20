# Compacting a chat from its menu (see Chat#compact!), as /compact does, and
# a compaction's summary, which the chat loads into a popover only when I
# ask to see it
class CompactionsController < ApplicationController
  include ChatScoped

  before_action :find_chat

  def create
    @chat.compact!
    done
  rescue Chat::CompactionError => e
    redirect_to_chat(alert: e.message)
  end

  def show
    @compaction = @chat.messages.find_by(id: params[:id], role: "compaction") or return head(:not_found)
  end
end
