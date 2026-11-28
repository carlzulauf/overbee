# A chat exported to a file (see ChatTransfer), imported from the project's
# new chat page as a new chat in the project
class ChatImportsController < ApplicationController
  MAX_SIZE = 200.megabytes

  def create
    @host = Host.enabled.find_by(name: params[:host_name]) or return head(:not_found)
    @project = HostProjects.for(@host).find(params[:key]) or return head(:not_found)
    file = params[:file]
    return back("Pick an exported chat's file to import") unless file.respond_to?(:read)
    return back("That file's too big to be an exported chat") if file.size > MAX_SIZE
    chat = ChatTransfer.import!(JSON.parse(file.read), project: @project)
    log_activity("chat import", host: @host.name, project: @project.key, chat: chat.id)
    redirect_to host_project_chat_url(@host, @project, chat), status: :see_other, notice: "Imported #{chat.title_or_default}"
  rescue JSON::ParserError
    back("That file isn't an exported chat")
  rescue ChatTransfer::Error, ActiveRecord::RecordInvalid => e
    back("Couldn't import the chat: #{e.message}")
  end

  private

  def back(alert)
    redirect_to new_host_project_chat_url(@host, @project), alert:, status: :see_other
  end
end
