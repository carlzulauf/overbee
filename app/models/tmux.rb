# tmux on a host. Targets use =name because tmux otherwise matches on prefixes.
class Tmux
  SessionInfo = Data.define(:name, :window_count, :attached, :activity, :created, :path) do
    def attached? = attached > 0
  end
  # agent is what Claude Code or pi in the window is doing: busy, waiting, idle
  # or nil, from the @claude and @pi options their hooks set on the window
  WindowInfo = Data.define(:session, :index, :active, :agent, :name) do
    def as_json(*) = { index:, active:, agent:, name: }
  end
  AGENT_STATES = %w[waiting busy idle] # most urgent first

  SESSION_FORMAT = "\#{session_name}:\#{session_windows}:\#{session_attached}:\#{session_activity}:\#{session_created}:\#{session_path}"
  WINDOW_FORMAT = "\#{session_name}:\#{window_index}:\#{window_active}:\#{@claude}:\#{@pi}:\#{window_name}"
  NAME = /\A[A-Za-z0-9_-]+\z/

  # The most urgent of the agents' states, so a window with both shows the
  # one that needs attention
  def self.agent_state(*states)
    AGENT_STATES.find { |state| states.include?(state) }
  end

  def initialize(host)
    @host = host
  end

  # Nil when the host couldn't be reached, and empty when tmux just isn't running
  def sessions
    return nil if @host.offline?
    result = @host.run("tmux", "list-sessions", "-F", SESSION_FORMAT, timeout: 4)
    return mark_unreachable unless result.success? || reachable?
    @host.mark_online!
    result.output.lines(chomp: true).map do |line|
      name, windows, attached, activity, created, path = line.split(":", 6)
      SessionInfo.new(name, windows.to_i, attached.to_i, Time.at(activity.to_i), Time.at(created.to_i), path)
    end.sort_by { |session| -session.activity.to_i }
  end

  def windows(session = nil)
    args = session ? ["-t", "=#{session}"] : ["-a"]
    result = @host.run("tmux", "list-windows", *args, "-F", WINDOW_FORMAT, timeout: 4)
    return [] unless result.success?
    result.output.lines(chomp: true).map do |line|
      name, index, active, claude, pi, window = line.split(":", 6)
      WindowInfo.new(name, index.to_i, active == "1", Tmux.agent_state(claude, pi), window)
    end
  end

  def exists?(session)
    @host.run("tmux", "has-session", "-t", "=#{session}").success?
  end

  def create(session, directory: nil)
    args = ["tmux", "new-session", "-d", "-s", session]
    directory = @host.expand_path(directory)
    args += ["-c", directory] if directory
    @host.run(*@host.scoped(*args), timeout: 10).success?
  end

  # The session's directory, where it was started
  def path(session)
    result = @host.run("tmux", "display-message", "-p", "-t", "=#{session}:", "\#{session_path}")
    result.output.strip.presence if result.success?
  end

  def kill(session)
    @host.run("tmux", "kill-session", "-t", "=#{session}").success?
  end

  def select_window(session, index)
    @host.run("tmux", "select-window", "-t", "=#{session}:#{index.to_i}").success?
  end

  # Enters copy mode, which leaves itself on scrolling back to the bottom
  def scroll(session, lines)
    target = "=#{session}:"
    if lines.positive?
      @host.run("tmux", "copy-mode", "-e", "-t", target)
      @host.run("tmux", "send-keys", "-X", "-N", lines.to_s, "-t", target, "scroll-up")
    else
      # outside copy mode this is an error, and there's nothing to scroll
      @host.run("tmux", "send-keys", "-X", "-N", (-lines).to_s, "-t", target, "scroll-down")
    end
  end

  def capture(session, lines: 2000)
    result = @host.run("tmux", "capture-pane", "-p", "-J", "-S", "-#{lines.to_i}", "-t", "=#{session}:", timeout: 8)
    result.output if result.success?
  end

  private

  def reachable?
    @host.local? || @host.run("true", timeout: 4).success?
  end

  def mark_unreachable
    @host.mark_offline!
    nil
  end
end
