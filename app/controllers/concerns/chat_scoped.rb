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

  # A form the chat page sent with Turbo, whose result reaches the page by
  # the chat's broadcasts, gets nothing back, so the page and what's being
  # typed in it stay as they are. Without Turbo, it's the chat again.
  def done
    respond_to do |format|
      format.turbo_stream { render turbo_stream: "" }
      format.html { redirect_to_chat }
    end
  end
end
