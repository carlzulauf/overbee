# A project's landing page, its default tool: what overbee knows about it,
# and the files uploaded to it. Its widgets will go here too.
class ProjectHomesController < ApplicationController
  before_action :find_project

  def show
    @project.touch_access!
    @app_header = {logo: :project, title: @project.name}
    @uploads = UploadsController.page(@project, 0)
  end

  private

  def find_project
    @host = Host.enabled.find_by(name: params[:host_name]) or return head(:not_found)
    @project = HostProjects.for(@host).find(params[:key]) or
      redirect_to(root_url, alert: "There's no project #{params[:key]} on #{@host.name}")
  end
end
