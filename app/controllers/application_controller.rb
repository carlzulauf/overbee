class ApplicationController < ActionController::Base
  # Its own name, as localhost cookies are shared with underbee's across ports
  SESSION_COOKIE = :overbee_session_id

  before_action :require_sign_in!
  before_action :recheck_if_due!

  helper_method :current_session, :current_user, :signed_in?, :current_emulator, :current_font, :current_theme, :daisy_theme, :theme_colors?

  # The daisyUI theme for each choice. Without one, the system's light or dark
  # setting picks between them, as application.css sets out.
  THEMES = { "light" => "emerald", "dark" => "abyss" }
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

  def require_sign_in!
    redirect_to sign_in_url unless signed_in?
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
      checked_at: Time.current,
    )
    cookies.signed.permanent[SESSION_COOKIE] = { value: @current_session.id, httponly: true, same_site: :lax }
  end

  def end_session!
    current_session&.destroy
    cookies.delete(SESSION_COOKIE)
    @current_session = nil
  end

  # Signs the user out when underbee says access is gone, but not when it's
  # down or erroring: logins outlive network partitions.
  def recheck_if_due!
    return unless current_session&.recheck_due?
    if current_session.check! == :revoked
      end_session!
      redirect_to sign_in_url, alert: "You've been signed out, as underbee no longer lets you into Overbee."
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

  # Rails' CSRF protection doesn't cover a raw socket, or the editor's own
  # requests, and browsers attach the cookie whichever page makes them.
  # Without this, a page on any other *.mrks.io app could open a shell with my
  # session. Host is the raw header, as seen on both of overbee's URLs, so no
  # configuration is needed.
  def same_origin?
    origin = URI(request.origin.to_s)
    expected = origin.port == origin.default_port ? origin.host : "#{origin.host}:#{origin.port}"
    origin.host.present? && expected == request.get_header("HTTP_HOST")
  rescue URI::InvalidURIError
    false
  end

  def log_activity(action, **details)
    fields = details.map { |key, value| "#{key}=#{value}" }.join(" ")
    Rails.logger.info "[overbee] #{action} user=#{current_user.display_name.inspect} #{fields}"
  end
end
