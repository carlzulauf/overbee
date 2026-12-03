# A project's page, its default tool: what overbee knows about it, its Ruby
# processes, and the files uploaded to it, each a widget (see Widgets).
class ProjectsController < ApplicationController
  before_action :find_project

  def show
    @project.touch_access!
    # Overbee's name on the left goes home, and the project's logo reloads this page
    @app_header = {logo: :project, logo_label: @project.name, logo_href: host_project_path(@host, @project)}
    Widgets.set_up(@project)
    # Ones of a kind that's gone are skipped
    @widgets = @project.widgets.sort_by { [it.position, it.id] }.select(&:kind_class)
  end

  private

  def find_project
    @host = Host.enabled.find_by(name: params[:host_name]) or return head(:not_found)
    @project = HostProjects.for(@host).find(params[:key]) or
      redirect_to(root_url, alert: "There's no project #{params[:key]} on #{@host.name}")
  end
end
