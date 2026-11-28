# A project's page, its default tool: what overbee knows about it, its Ruby
# processes, and the files uploaded to it. Its widgets will go here too.
class ProjectsController < ApplicationController
  before_action :find_project

  def show
    @project.touch_access!
    # In the desktop app, the title reloads this page, which it has no other way to do
    @app_header = {logo: :project, title: @project.name, href: (host_project_path(@host, @project) if desktop?)}
    @uploads = UploadsController.page(@project, 0)
  end

  private

  def find_project
    @host = Host.enabled.find_by(name: params[:host_name]) or return head(:not_found)
    @project = HostProjects.for(@host).find(params[:key]) or
      redirect_to(root_url, alert: "There's no project #{params[:key]} on #{@host.name}")
  end
end
