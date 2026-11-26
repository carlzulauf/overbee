# rbbot-ruby (nix/rbbot-ruby.nix) on a host: the ruby overbee runs there
# when it has nothing better, with rbbot's extension gems, and tproj. It's
# the store path overbee was built with (OVERBEE_RBBOT_RUBY), which this
# machine has already, and which an SSH host gets with `nix copy` the first
# time it's wanted, as the editor does (see Host#copy_store_path), with a GC
# root there so it stays.
#
# Copying takes a while the first time, so one copy runs at a time for a
# host, in a thread of its own, and a host it failed on isn't tried again
# for a minute. Whether it's there is kept by host name, for the process.
class RbbotRuby
  COPY_TIMEOUT = 300
  RETRY = 60.seconds

  State = Struct.new(:lock, :ready, :failed_at, :thread)

  # Run on the host as sh -c, with the package as $1: it says "missing" when
  # the host hasn't the package, and otherwise roots it, if it isn't already.
  # On one line, as any login shell passes it on.
  PLACE = <<~SH.squish
    [ -x "$1/bin/ruby" ] || { echo missing; exit 0; };
    root="$HOME/.cache/overbee/rbbot-ruby";
    [ "$(readlink "$root")" = "$1" ] || { mkdir -p "$HOME/.cache/overbee"; nix-store --realise "$1" --add-root "$root" >/dev/null 2>&1; };
    echo ok
  SH

  def self.package
    ENV["OVERBEE_RBBOT_RUBY"].presence
  end

  # The package's path on the host, or nil when overbee has no package, or
  # it isn't there yet. Waiting, it's copied there first, if it can be;
  # otherwise the copy starts and this answers at once.
  def self.on(host, wait: true)
    return unless package
    return package if host.local?
    state = states.compute_if_absent(host.name) { State.new(Mutex.new) }
    return package if state.ready
    thread = state.lock.synchronize do
      next if state.failed_at&.after?(RETRY.ago)
      state.thread = nil unless state.thread&.alive?
      state.thread ||= Thread.new { place(host, state) }
    end
    thread&.join(COPY_TIMEOUT + 10) if wait
    package if state.ready
  end

  def self.states = @states ||= Concurrent::Map.new

  def self.place(host, state)
    Thread.current.name = "rbbot-ruby-copy"
    Thread.current.report_on_exception = false
    error = place!(host)
    if error
      Rails.logger.warn "[overbee] rbbot-ruby on #{host.name}: #{error}"
      state.failed_at = Time.current
    else
      state.ready = true
    end
  rescue => e
    Rails.logger.error "[overbee] rbbot-ruby on #{host.name}: #{e.class}: #{e.message}"
    state.failed_at = Time.current
  end

  # The error, or nil once it's there
  def self.place!(host)
    line = run_place(host)
    if line == "missing"
      error = host.copy_store_path(package, what: "rbbot-ruby", timeout: COPY_TIMEOUT) and return error
      line = run_place(host)
    end
    "couldn't reach #{host.name}" unless line == "ok"
  end

  def self.run_place(host)
    host.run("sh", "-c", PLACE, "rbbot-ruby", package, timeout: 30).output.lines.last.to_s.strip
  end
  private_class_method :place, :place!, :run_place
end
