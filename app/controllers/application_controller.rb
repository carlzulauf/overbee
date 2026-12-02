class ApplicationController < ActionController::Base
  # Its own name, as localhost cookies are shared with underbee's across ports
  SESSION_COOKIE = :overbee_session_id

  before_action :require_sign_in!
  before_action :recheck_if_due!

  helper_method :current_session, :current_user, :signed_in?, :current_emulator, :current_font, :current_theme, :daisy_theme, :theme_colors?, :chat_tools?, :current_project_action, :desktop?, :desktop_page_info

  # The daisyUI theme for each choice. Without one, the system's light or dark
  # setting picks between them, as application.css sets out.
  THEMES = {"light" => "emerald", "dark" => "abyss"}
  THEME_CHOICES = [["Auto", "auto"], ["Light", "light"], ["Dark", "dark"]]

  private

  def current_session
    return @current_session if defined?(@current_session)
    id = cookies.signed[SESSION_COOKIE]
    @current_session = id && Session.includes(:user).find_by(id: id)
  end

  def current_user
    current_session&.user
  end

  def signed_in?
    current_session.present?
  end

  # A page asked for signed out is where signing in goes back to
  def require_sign_in!
    sign_in_locally! if Overbee.open? && !signed_in?
    return if signed_in?
    remember_page
    redirect_to signed_out_url
  end

  # Where signing in goes back to: this page, as it's most pages
  def remember_page
    session[:return_to] = request.fullpath if request.get? && request.format.html?
  end

  # Where a page asked for signed out sends the browser instead
  def signed_out_url = sign_in_url

  # Development and native skip underbee: every browser is signed in as the
  # local user (see Overbee.open?)
  def sign_in_locally!
    @current_session = Overbee.local_user.sessions.create!(user_agent: request.user_agent, ip_address: request.remote_ip, checked_at: Time.current)
    cookies.signed.permanent[SESSION_COOKIE] = {value: @current_session.id, httponly: true, same_site: :lax}
  end

  def start_session!(user, credentials)
    end_session!
    reset_session
    @current_session = user.sessions.create!(
      user_agent: request.user_agent,
      ip_address: request.remote_ip,
      access_token: credentials.token,
      refresh_token: credentials.refresh_token,
      expires_at: credentials.expires_in.to_i.seconds.from_now,
      checked_at: Time.current
    )
    cookies.signed.permanent[SESSION_COOKIE] = {value: @current_session.id, httponly: true, same_site: :lax}
  end

  def end_session!
    current_session&.destroy
    cookies.delete(SESSION_COOKIE)
    @current_session = nil
  end

  # Signs the user out when underbee says access is gone, but not when it's
  # down or erroring: logins outlive network partitions.
  def recheck_if_due!
    return if Overbee.open?
    return unless current_session&.recheck_due?
    if current_session.check! == :revoked
      current_user.cli_tokens.delete_all
      end_session!
      redirect_to signed_out_url, alert: "You've been signed out, as underbee no longer lets you into Overbee."
    end
  end

  # ?emulator=<id> for this page only, or else this device's choice
  def current_emulator
    @current_emulator ||= Emulator.pick(params[:emulator], cookies[:overbee_emulator])
  end

  # This device's terminal font
  def current_font
    @current_font ||= TerminalFont.pick(cookies[:overbee_font])
  end

  # "light", "dark", or nil to follow the system, as this device chose
  def current_theme
    cookies[:overbee_theme].presence_in(THEMES.keys)
  end

  def daisy_theme
    THEMES[current_theme]
  end

  # Whether terminals take the theme's colors, or a classic terminal's light or dark
  def theme_colors?
    cookies[:overbee_theme_colors] != "off"
  end

  # What clicking a project on the dashboard opens, as this device chose
  def current_project_action
    ProjectAction.pick(cookies[:overbee_project_action])
  end

  # Whether the page is in the desktop app (desktop/), whose web views add
  # OverbeeDesktop to their user agent
  def desktop?
    request.user_agent.to_s.include?("OverbeeDesktop")
  end

  # The project and tool a page is, which the desktop app groups its tabs by,
  # with the ways to the project's other tools
  def desktop_page_info
    return unless @host && @project
    tool = {"projects" => "home", "chats" => "rbbot", "compactions" => "rbbot", "terminals" => "terminal", "editors" => "editor"}[controller_name]
    return unless tool
    tools = {"home" => host_project_path(@host, @project), "rbbot" => new_host_project_chat_path(@host, @project)}
    tools["terminal"] = new_host_project_terminal_path(@host, @project) if @project.terminal?
    tools["editor"] = host_project_editor_path(@host, @project) if Editor.available?
    {host: @host.name, local: @host.local?, key: @project.key, name: @project.short_name, tool:, tools:}
  end

  # Whether rbbot's chats show their tool calls (see ChatToolsController)
  def chat_tools?
    cookies[:overbee_chat_tools] != "hidden"
  end

  # Rails' CSRF protection doesn't cover a raw socket, or the editor's own
  # requests, and browsers attach the cookie whichever page makes them.
  # Without this, a page on any other *.mrks.io app could open a shell with my
  # session.
  def same_origin?
    Overbee.same_origin?(request)
  end

  def log_activity(action, **details)
    fields = details.map { |key, value| "#{key}=#{value}" }.join(" ")
    Rails.logger.info "[overbee] #{action} user=#{current_user.display_name.inspect} #{fields}"
  end
end
