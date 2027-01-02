# Saves a message input as it's typed in: a chat's, or the project's new
# chat's (see ChatInput)
class ChatInputsController < ApplicationController
  include ChatScoped
  include KeepsChatInput

  before_action :find_chat, if: -> { params[:chat_id] }
  before_action :find_project, unless: -> { params[:chat_id] }

  def update
    keep_input(params[:content], @chat)
    head :no_content
  end

  private

  def find_project
    @host = Host.enabled.find_by(name: params[:host_name]) or return head(:not_found)
    @project = @host.projects.find_by(key: params[:key]) or return head(:not_found)
  end
end
