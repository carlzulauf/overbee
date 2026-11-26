# Boot, timed in fresh processes, since a process boots once. Each case runs
# with bootsnap's cache warm, with it emptied before each run (as a first
# start after an install or a change to the gems would be), and with
# bootsnap off. The cache is the suite's own, never tmp/cache.
require "net/http"

module Bench
  module Boot
    MODES = {"bootsnap warm" => :warm, "bootsnap cold" => :cold, "no bootsnap" => :off}
    SERVER_TIMEOUT = 120

    module_function

    # `rails runner nil`: boot and nothing else. development loads code as
    # it's used; native loads all of it up front, as the package will.
    def run
      %w[development native].flat_map do |environment|
        MODES.map do |label, mode|
          env, before = setup(environment, mode)
          Bench.measure("boot", "rails runner, #{environment}, #{label}", runs: Bench.runs(5), warmup: 1, before:) do
            Bench.run!(env, RbConfig.ruby, "bin/rails", "runner", "nil", log: "boot")
          end
        end
      end
    end

    # From spawning `rails server` in native to its first 200 from /up: the
    # desktop app's spinner
    def server
      MODES.map do |label, mode|
        env, before = setup("native", mode)
        Bench.measure("server", "first /up, native, #{label}", runs: Bench.runs(3), warmup: 1, before:,
          self_timed: true) { serve(env) }
      end
    end

    def setup(environment, mode)
      cache = File.join(Bench.dir, "bootsnap-#{environment}")
      env = Bench.child_env("RAILS_ENV" => environment)
      env = (mode == :off) ? env.merge("DISABLE_BOOTSNAP" => "1") : env.merge("BOOTSNAP_CACHE_DIR" => cache)
      [env, (-> { FileUtils.rm_rf(cache) } if mode == :cold)]
    end

    # Starts a server, waits for /up, and stops it, returning the wait
    def serve(env)
      port = free_port
      started = Bench.clock
      pid = Bench.spawn(env.merge("PORT" => port.to_s), RbConfig.ruby, "bin/rails", "server", "-b", "127.0.0.1",
        "-p", port.to_s, "-P", File.join(Bench.dir, "server.pid"), log: "server")
      exited = false
      until up?(port)
        if Process.wait(pid, Process::WNOHANG)
          exited = true
          Bench.fail!("the server exited (#{$?})", "server")
        end
        Bench.fail!("the server didn't answer in #{SERVER_TIMEOUT}s", "server") if Bench.clock - started > SERVER_TIMEOUT
        sleep 0.01
      end
      (Bench.clock - started) * 1000
    ensure
      stop(pid) if pid && !exited
    end

    def up?(port)
      Net::HTTP.start("127.0.0.1", port, open_timeout: 0.2, read_timeout: 2) { it.get("/up").code == "200" }
    rescue SystemCallError, IOError, Timeout::Error, Net::HTTPBadResponse
      false
    end

    # TERM to its process group, then KILL if it's still there in 10s
    def stop(pid)
      Process.kill("TERM", -pid)
      deadline = Bench.clock + 10
      until Process.wait(pid, Process::WNOHANG)
        if Bench.clock > deadline
          Process.kill("KILL", -pid)
          Process.wait(pid)
          break
        end
        sleep 0.05
      end
    rescue Errno::ESRCH, Errno::ECHILD
    end

    def free_port
      server = TCPServer.new("127.0.0.1", 0)
      server.addr[1]
    ensure
      server&.close
    end
  end
end
