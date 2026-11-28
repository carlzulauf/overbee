# A project's page, its default tool: what overbee knows about it, its Ruby
# processes, and the files uploaded to it. Its widgets will go here too.
class ProjectsController < ApplicationController
  before_action :find_project

  def show
    @project.touch_access!
    # Overbee's name on the left goes home, and the project's logo reloads this page
    @app_header = {logo: :project, logo_label: @project.name, logo_href: host_project_path(@host, @project)}
    @uploads = UploadsController.page(@project, 0)
  end

  private

  def find_project
    @host = Host.enabled.find_by(name: params[:host_name]) or return head(:not_found)
    @project = HostProjects.for(@host).find(params[:key]) or
      redirect_to(root_url, alert: "There's no project #{params[:key]} on #{@host.name}")
  end
end
