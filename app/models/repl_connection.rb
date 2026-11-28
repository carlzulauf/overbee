# A browser's terminal joined to a REPL in a resident Ruby process (see
# Rbbot::Resident): a TerminalConnection whose PTY runs the client's
# attach, which hands the PTY to the process for Pry, rather than tmux.
# There's no tmux behind it, so no windows and no scrolling through
# tmux's history; when Pry's done, the page goes back where it came from.
class ReplConnection < TerminalConnection
  # The connections and latencies are TerminalConnection's, kept in its own
  # class's instance variables
  class << self
    delegate :register, :unregister, :record_latency, to: TerminalConnection
  end

  private

  def send_windows = nil

  def perform(*) = nil

  def finish_session
    send_control(type: "exit", session_alive: true)
    @driver.close
  end
end
