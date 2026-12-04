# The widgets on a project's page (see Widgets): added from the page's cog
# menu, their settings changed, moved and taken off from each one's menu,
# each going back to the page; a lazy one's contents, for its frame; and the
# file a Show file widget shows, for its image, video or frame.
class ProjectWidgetsController < ApplicationController
  before_action :find_project
  before_action :find_widget, except: :create

  # The widget's card, for its frame, which takes the contents from it. One
  # that refreshes (Widgets::PullRequests) is refreshed first, if what it
  # has is stale, or with refresh=force, whatever its age.
  def show
    widget = @record.widget
    widget.refresh!(force: params[:refresh] == "force") if params[:refresh].present? && widget.respond_to?(:refresh!)
    render widget.component, layout: false
  end

  def create
    record = @project.widgets.new(kind: params[:kind].to_s)
    if record.save
      redirect_to page(anchor: helpers.dom_id(record)), status: :see_other
    else
      redirect_to page, alert: "Couldn't add it: #{record.errors.full_messages.to_sentence}", status: :see_other
    end
  end

  def update
    names = @record.kind_class.setting_options.keys
    if @record.update_settings(params.fetch(:settings, {}).permit(*names))
      redirect_to page(anchor: helpers.dom_id(@record)), status: :see_other
    else
      redirect_to page, alert: "Couldn't save its settings: #{@record.errors[:settings].to_sentence}", status: :see_other
    end
  end

  def move
    @record.move!((params[:direction] == "up") ? -1 : 1)
    redirect_to page(anchor: helpers.dom_id(@record)), status: :see_other
  end

  def destroy
    @record.destroy
    redirect_to page, status: :see_other
  end

  # The file, as the browser shows it. Sandboxed, as UploadsController#serve
  # is: a page's script runs in an opaque origin that can't reach overbee.
  def file
    widget = @record.widget
    return head(:not_found) unless widget.respond_to?(:file)
    data = widget.file.raw
    response.headers.merge!(UploadsController::SANDBOX)
    send_data data, filename: widget.file.name, type: widget.file.content_type, disposition: "inline"
  rescue ProjectFile::Error => e
    render plain: e.message, status: :not_found
  end

  private

  def page(**options) = host_project_path(@host, @project, **options)

  # Its page saves the project, so one with widgets is a record
  def find_project
    @host = Host.enabled.find_by(name: params[:host_name]) or return head(:not_found)
    @project = @host.projects.find_by(key: params[:key]) or head(:not_found)
  end

  def find_widget
    @record = @project.widgets.find_by(id: params[:id])
    head(:not_found) unless @record&.kind_class
  end
end
