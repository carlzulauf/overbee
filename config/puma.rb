# This configuration file will be evaluated by Puma. The top-level methods that
# are invoked here are part of Puma's configuration DSL. For more information
# about methods provided by the DSL, see https://puma.io/puma/Puma/DSL.html.
#
# Puma starts a configurable number of processes (workers) and each process
# serves each request in a thread from an internal thread pool.
#
# You can control the number of workers using ENV["WEB_CONCURRENCY"]. You
# should only set this value when you want to run 2 or more workers. The
# default is already 1. You can set it to `auto` to automatically start a worker
# for each available processor.
#
# The ideal number of threads per worker depends both on how much time the
# application spends waiting for IO operations and on how much you wish to
# prioritize throughput over latency.
#
# As a rule of thumb, increasing the number of threads will increase how much
# traffic a given process can handle (throughput), but due to CRuby's
# Global VM Lock (GVL) it has diminishing returns and will degrade the
# response time (latency) of the application.
#
# The default is set to 3 threads as it's deemed a decent compromise between
# throughput and latency for the average Rails application.
#
# Any libraries that use a connection pool or another resource pool should
# be configured to provide at least as many connections as the number of
# threads. This includes Active Record's `pool` parameter in `database.yml`.
threads_count = ENV.fetch("RAILS_MAX_THREADS", 3)
threads threads_count, threads_count

# The native environment has no sign in, so it only listens on this machine:
# 127.0.0.1 unless told otherwise, and it stops when it's been told otherwise.
# The default host comes first, since `port` binds to whatever it is then.
if ENV["RAILS_ENV"] == "native"
  set_default_host "127.0.0.1"
  after_booted do
    exposed = ObjectSpace.each_object(TCPServer).reject(&:closed?).map(&:local_address)
      .reject { |address| address.ipv4_loopback? || address.ipv6_loopback? }
    if exposed.any?
      warn "overbee: the native environment has no sign in, so it won't listen on #{exposed.map(&:inspect_sockaddr).join(", ")}. Bind it to 127.0.0.1."
      Process.kill("TERM", Process.pid)
    end
  end
end

# Specifies the `port` that Puma will listen on to receive requests; default is 3000.
port ENV.fetch("PORT", 3000)

# Allow puma to be restarted by `bin/rails restart` command.
plugin :tmp_restart

# Specify the PID file. Defaults to tmp/pids/server.pid in development.
# In other environments, only set the PID file if requested.
pidfile ENV["PIDFILE"] if ENV["PIDFILE"]

# rbbot's replies run in this process, and stop with it. Once it's up again,
# any that were going are marked interrupted. The chats' Ruby processes are
# stopped too, on every host, so none outlives a change to how they work,
# in a thread of their own, as an SSH host can be slow to answer. Then the
# replies that were cut short are carried on (see Chat.resume_after_restart!),
# after the processes are stopped, so a reply's first script isn't run in
# one about to be; and the processes are checked on every minute (see
# RubyProcess).
after_booted do
  interrupted = Rails.application.executor.wrap { Chat.interrupt_unfinished! }
  Thread.new do
    Thread.current.name = "ruby-process-stop-all"
    begin
      Rails.application.executor.wrap { RubyProcess.stop_all! }
    rescue => e
      Rails.logger.warn "[overbee] stopping the Ruby processes at boot failed: #{e.class}: #{e.message}"
    end
    begin
      Rails.application.executor.wrap { Chat.resume_after_restart!(interrupted) }
    rescue => e
      Rails.logger.error "[overbee] carrying on the chats the restart cut short failed: #{e.class}: #{e.message}"
    end
    RubyProcess.monitor
    # Waits the models set wake their chats once they're over, kept in the
    # database, so one that came due while overbee was down wakes now
    ChatWait.monitor
    # Chats nobody's used in a week, past each project's 25 most recent,
    # are archived hourly
    ChatArchiver.monitor
  end
end
