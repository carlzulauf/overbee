# The editor for a project's directory: its page, which waits for the
# host's editor server to start, and the proxy to that server
class EditorsController < ApplicationController
  # VS Code's own themes for each of overbee's choices. Auto follows the
  # system's light or dark setting, as overbee itself does.
  THEMES = {
    "light" => { "workbench.colorTheme" => "Default Light Modern", "window.autoDetectColorScheme" => false },
    "dark" => { "workbench.colorTheme" => "Default Dark Modern", "window.autoDetectColorScheme" => false },
    nil => { "window.autoDetectColorScheme" => true },
  }

  # The proxy's requests are the editor's own, which knows nothing of
  # overbee's tokens; same_origin? stands in for them
  skip_forgery_protection only: :proxy
  before_action :find_host
  before_action :require_editor
  layout "editor", only: :show

  def show
    @project = HostProjects.for(@host).find(params[:key])
    unless @project
      redirect_to root_url, alert: "There's no project #{params[:key]} on #{@host.name}"
      return
    end
    @project.touch_access!
    log_activity("editor", host: @host.name, project: @project.key)
    @editor = Editor.new(@host)
  end

  # Starts the host's editor if it isn't running, and says how that's going
  def start
    render json: Editor.new(@host).status
  end

  # Exiting the editor stops its server
  def stop
    Editor.new(@host).stop
    head :no_content
  end

  def proxy
    return head(:upgrade_required) if request.headers["Upgrade"].present? && !WebSocket::Driver.websocket?(request.env)
    return head(:forbidden) if needs_same_origin? && !same_origin?

    editor = Editor.new(@host)
    # A page load and the editor's socket check the server's really there, so
    # an editor whose server has gone starts it again
    upstream = editor.connect(check: workbench_page?(editor) || websocket?) || editor.reconnect
    return head(:bad_gateway) unless upstream

    if workbench_page?(editor)
      EditorProxy.start(request.env, upstream:, path: request.original_fullpath, workbench:, script: helpers.asset_path("editor_workbench.js"))
    else
      EditorProxy.start(request.env, upstream:, path: request.original_fullpath)
    end
    # Puma has handed over the socket, and ignores whatever's returned
    head :ok
  end

  private

  def find_host
    # The proxy's path is only parsed this far, as its query is the editor's
    name = request.path_parameters[:host_name]
    @host = Host.enabled.find_by(name: name) or head(:not_found)
  end

  def require_editor
    head(:not_found) unless Editor.available?
  end

  # Reading is harmless, but a socket or a write could come from any page
  def needs_same_origin?
    websocket? || !(request.get? || request.head?)
  end

  def websocket?
    WebSocket::Driver.websocket?(request.env)
  end

  # Routing drops a trailing slash from request.path, so the original is checked
  def workbench_page?(editor)
    request.get? && request.original_fullpath.split("?").first.chomp("/") == editor.base_path
  end

  # Options for the workbench, merged into what the server gives it: the
  # editor's settings, with overbee's theme, as defaults. Trust is the
  # workbench's own option, rather than a setting, so every folder is simply
  # trusted, with no prompt and no restricted mode. Overbee's links open
  # without asking.
  def workbench
    {
      "enableWorkspaceTrust" => false,
      "configurationDefaults" => Editor.settings.merge(THEMES.fetch(current_theme)),
      "productConfiguration" => { "linkProtectionTrustedDomains" => [Editor::LINKS] },
    }
  end
end
