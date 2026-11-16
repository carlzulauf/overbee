# Finds the chat a request is about, by its project's saved record rather
# than HostProjects, which would ask the host for its sessions each time
module ChatScoped
  extend ActiveSupport::Concern

  private

  def find_chat
    @host = Host.enabled.find_by(name: params[:host_name]) or return head(:not_found)
    @project = @host.projects.find_by(key: params[:key]) or return head(:not_found)
    @chat = @project.chats.find_by(id: params[:chat_id] || params[:id]) or return head(:not_found)
  end

  def chat_url_for(chat = @chat)
    host_project_chat_url(@host, @project, chat)
  end

  def redirect_to_chat(**options)
    redirect_to chat_url_for, status: :see_other, **options
  end
end
