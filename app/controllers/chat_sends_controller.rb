# Sending a chat to another machine's overbee, from its menu: the overbees
# there are, scanned for as the popover opens (see ChatDestination), and a
# Send for each, which runs in a ChatSendJob
class ChatSendsController < ApplicationController
  include ChatScoped

  before_action :find_chat

  def self.row_key(host_name, port) = "#{host_name}-#{port || "off"}"

  def index
    @destinations = ChatDestination.scan.sort_by { [it.host.id, it.port.to_i] }
  end

  def create
    port = params[:port].presence&.to_i
    host = Host.enabled.find_by(name: params[:machine].to_s) or return head(:not_found)
    key = self.class.row_key(host.name, port)
    return render_row(key, state: :failed, message: "Wait until the reply's done to send this chat.") if @chat.busy?
    ChatSendJob.perform_later(@chat.id, host.name, port)
    log_activity("chat send", chat: @chat.id, to: key)
    render_row(key, state: :sending)
  end

  private

  def render_row(key, **locals)
    respond_to do |format|
      format.turbo_stream do
        render turbo_stream: turbo_stream.replace("chat-send-#{key}", partial: "chat_sends/destination",
          locals: {chat: @chat, key:, destination: nil, label: params[:label].to_s.truncate(80), **locals})
      end
      format.html { redirect_to_chat }
    end
  end
end
