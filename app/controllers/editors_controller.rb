# The editor for a tmux session's directory: its page, which waits for the
# host's editor server to start, and the proxy to that server
class EditorsController < ApplicationController
  # Defaults for the editor, which its own settings override. It opens
  # straight to the folder, with no tour and no AI chat that isn't set up.
  # Trust is the workbench's own option, rather than a setting, so every
  # folder is simply trusted, with no prompt and no restricted mode.
  DEFAULTS = {
    "workbench.startupEditor" => "none",
    "workbench.tips.enabled" => false,
    "chat.disableAIFeatures" => true,
    "workbench.secondarySideBar.defaultVisibility" => "hidden",
  }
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
    @session = params[:name]
    @folder = @host.tmux.path(@session)
    unless @folder
      redirect_to root_url, alert: "#{@session} isn't running on #{@host.name}"
      return
    end
    log_activity("editor", host: @host.name, session: @session)
    @editor = Editor.new(@host)
  end

  # Starts the host's editor if it isn't running, and says how that's going
  def start
    render json: Editor.new(@host).status
  end

  def proxy
    return head(:upgrade_required) if request.headers["Upgrade"].present? && !WebSocket::Driver.websocket?(request.env)
    return head(:forbidden) if needs_same_origin? && !same_origin?

    editor = Editor.new(@host)
    # A page load and the editor's socket check the server's really there, so
    # an editor whose server has gone starts it again
    upstream = editor.connect(check: workbench_page?(editor) || websocket?) || editor.reconnect
    return head(:bad_gateway) unless upstream

    EditorProxy.start(request.env, upstream:, path: request.original_fullpath, workbench: (workbench if workbench_page?(editor)))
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

  # Options for the workbench, merged into what the server gives it
  def workbench
    { "enableWorkspaceTrust" => false, "configurationDefaults" => DEFAULTS.merge(THEMES.fetch(current_theme)) }
  end
end
