module Rbbot
  # Runs a script on a host, in a directory, as a shell there would: `ruby -`
  # through Host's argv and SSH path, with only Host::INHERITED_ENV of
  # overbee's environment.
  #
  # The ruby is the project's (LAUNCH). In a project with a flake, in its
  # directory or else at its git root, the script runs in the flake's dev
  # shell, so `system("rails", "db:migrate")` works as it would there. Its
  # ruby is the dev shell's, or rbbot-ruby (see RbbotRuby) when the dev
  # shell has none. With no flake, it's the host's ruby, or rbbot-ruby when
  # the host has none.
  #
  # The script doesn't go to `ruby -` directly. A small wrapper (WRAPPER)
  # reads it from stdin, hands it to `ruby -` in a process group of its own,
  # and then waits on stdin. Overbee keeps stdin open until the run ends, so
  # closing it is how a run is stopped: over SSH, the remote wrapper sees the
  # end of its input and kills the script's process group, which killing the
  # local ssh alone wouldn't do. Whatever's still running a few seconds after
  # that is killed here.
  #
  #   run = Rbbot::Runner.new(host, "/home/carl/projects/overbee").start(source) { |stream, text| ... }
  #   run.stop    # from another thread, say a Stop button's
  #   run.wait    # => Rbbot::Runner::Result
  class Runner
    Result = Data.define(:stdout, :stderr, :exit_status, :duration, :status, :truncated) do
      def success? = status == :ran && exit_status == 0
    end

    TIMEOUT = 180
    # What a NUL in a script's output becomes, ␀. Rails quotes values into the
    # SQL when prepared statements are off, as query log tags turn them off
    # in development, and SQLite reads the SQL only as far as a NUL, so one
    # in output that's saved fails the save.
    NUL = "\u2400"
    # How much of each stream is kept, in bytes. The model sees far less (see
    # Rbbot.truncate); this just keeps a runaway script from filling memory.
    KEEP = 4.megabytes
    # How long a stopped run has to end before it's killed
    KILL_GRACE = 3
    # How long output is read after the process ends. A backgrounded SSH
    # ControlMaster holds stderr open, so the end of it can't be waited for.
    READ_GRACE = 1

    # A stream's bytes as text: what isn't UTF-8 becomes U+FFFD, and a NUL ␀
    def self.text(bytes) = bytes.dup.force_encoding(Encoding::UTF_8).scrub.tr("\0", NUL)

    # Read from stdin by the ruby on the host, so the host needs nothing but
    # a ruby. Leftover processes the script started are killed with it, since
    # they'd hold its output open. The script's output isn't buffered, so it
    # streams to the chat as it's written: a file in a private temporary
    # directory, required first, syncs it, which leaves the script's own
    # line numbers alone. A prelude (rbbot's extensions, see
    # Rbbot::Extensions) is required after it, from a file of its own there.
    WRAPPER = <<~RUBY
      require "tmpdir"
      size, prelude_size = $stdin.gets.split.map { |number| Integer(number) }
      source = $stdin.read(size)
      prelude = $stdin.read(prelude_size.to_i).to_s
      dir = Dir.mktmpdir("rbbot")
      sync = File.join(dir, "sync.rb")
      File.write(sync, "$stdout.sync = true\n$stderr.sync = true\n")
      requires = ["-r", sync]
      unless prelude.empty?
        File.write(File.join(dir, "prelude.rb"), prelude)
        requires.push("-r", File.join(dir, "prelude.rb"))
      end
      reader, writer = IO.pipe
      pid = spawn(RbConfig.ruby, *requires, "-", in: reader, pgroup: true)
      reader.close
      writer.write(source)
      writer.close
      kill = -> { Process.kill("KILL", -pid) rescue nil }
      Thread.new { $stdin.read; kill.call }
      _, status = Process.wait2(pid)
      kill.call
      FileUtils.remove_entry(dir) rescue nil
      exit(status.exitstatus || 128 + status.termsig)
    RUBY

    # Run as sh -c on the host, with the directory and rbbot-ruby's path
    # (empty when there's none) as $1 and $2, and ruby's arguments after.
    # A dev shell's PATH comes before the host's, so a ruby there that isn't
    # the one the host's PATH had is the dev shell's own. An .envrc direnv
    # has allowed comes first: it's the project's environment as my shell
    # has it, which may be a flake kept outside the repo (`use flake
    # "path:..."`), or a .env, and it runs through `direnv exec`, quietly,
    # with no warning about a dirty tree either, unless NIX_CONFIG is set.
    # Without one, a flake.nix git doesn't track yet is no flake, as nix
    # won't read it. nix develop gets --no-write-lock-file, so a flake with
    # no lock is left without one, and no warning about a dirty tree, which
    # would be the script's stderr. On one line, as any login shell passes
    # it on.
    LAUNCH = <<~SH.squish
      dir="$1"; fallback="$2"; shift 2;
      cd "$dir" || exit 1;
      flake="";
      if [ -f flake.nix ]; then flake="$PWD";
      elif root=$(git rev-parse --show-toplevel 2>/dev/null) && [ -f "$root/flake.nix" ]; then flake="$root"; fi;
      if [ -n "$flake" ] && git -C "$flake" rev-parse --git-dir >/dev/null 2>&1 && ! git -C "$flake" ls-files --error-unmatch flake.nix >/dev/null 2>&1; then flake=""; fi;
      RBBOT_HOST_RUBY=$(command -v ruby); RBBOT_FALLBACK="$fallback"; export RBBOT_HOST_RUBY RBBOT_FALLBACK;
      pick='host="$RBBOT_HOST_RUBY"; fallback="$RBBOT_FALLBACK"; unset RBBOT_HOST_RUBY RBBOT_FALLBACK;
        r=$(command -v ruby);
        if [ -n "$r" ] && [ "$r" != "$host" ]; then exec "$r" "$@"; fi;
        if [ -n "$fallback" ]; then exec "$fallback/bin/ruby" "$@"; fi;
        if [ -n "$r" ]; then exec "$r" "$@"; fi;
        echo "rbbot: there is no ruby here" >&2; exit 127';
      if command -v direnv >/dev/null; then
        case "$(direnv status 2>/dev/null)" in *"Found RC allowed 0"*|*"Found RC allowed true"*)
          DIRENV_LOG_FORMAT=""; export DIRENV_LOG_FORMAT;
          if [ -z "$NIX_CONFIG" ]; then NIX_CONFIG="warn-dirty = false"; export NIX_CONFIG; fi;
          exec direnv exec "$PWD" sh -c "$pick" sh "$@";;
        esac;
      fi;
      if [ -n "$flake" ] && command -v nix >/dev/null; then
        exec nix --quiet --option warn-dirty false develop --no-write-lock-file "$flake" --command sh -c "$pick" sh "$@";
      fi;
      RBBOT_HOST_RUBY=""; exec sh -c "$pick" sh "$@"
    SH

    attr_reader :host, :directory, :timeout

    def initialize(host, directory, timeout: TIMEOUT)
      @host = host
      @directory = directory
      @timeout = timeout
    end

    # Starts the script, returning a Run. A block gets output as it comes,
    # as (:stdout or :stderr, text). A prelude is Ruby required before the
    # script, in its process.
    def start(source, prelude: nil, &on_output)
      Run.new(command, source, prelude:, timeout:, on_output:).tap(&:start)
    end

    def run(source, prelude: nil, &)
      start(source, prelude:, &).wait
    end

    # Host#run's own argv and SSH path
    def command
      host.command("sh", "-c", LAUNCH, "rbbot", directory, RbbotRuby.on(host).to_s, "-e", WRAPPER)
    end

    # One run of a script, which can be waited on or stopped
    class Run
      attr_reader :started_at

      def initialize(argv, source, timeout:, prelude: nil, on_output: nil)
        @argv = argv
        @source = source
        @prelude = prelude.to_s
        @timeout = timeout
        @on_output = on_output
        @output = {stdout: +"", stderr: +""}
        @truncated = false
        @lock = Mutex.new
      end

      def start
        @started_at = monotonic
        child_stdin, @stdin = IO.pipe
        readers = {stdout: IO.pipe, stderr: IO.pipe}
        @pid = Process.spawn(Host.child_env, *@argv, in: child_stdin, out: readers[:stdout][1], err: readers[:stderr][1],
          pgroup: true, unsetenv_others: true)
        [child_stdin, *readers.values.map(&:last)].each(&:close)
        @waiter = Process.detach(@pid)
        @readers = readers.map { |stream, (io, _)| read(stream, io) }
        write_source
        self
      rescue SystemCallError => e
        @failure = "Couldn't start #{@argv.first}: #{e.message}"
        self
      end

      # Waits for the run to end, stopping it at the timeout
      def wait
        return failed if @failure
        stop(:timed_out) unless @waiter.join(@timeout)
        status = @waiter.value
        @stdin.close unless @stdin.closed?
        @readers.each { |reader| reader.join(READ_GRACE) || reader.kill }
        Result.new(stdout: text(:stdout), stderr: text(:stderr), exit_status: status.exitstatus || (128 + status.termsig.to_i),
          duration: monotonic - started_at, status: @stopped || :ran, truncated: @truncated)
      end

      # Ends the run, from any thread. It's killed if it hasn't ended a few
      # seconds after its input closes.
      def stop(reason = :stopped)
        @lock.synchronize do
          return if @stopped || @failure || !@waiter&.alive?
          @stopped = reason
          @stdin.close unless @stdin.closed?
        end
        Thread.new do
          Process.kill("KILL", -@pid) unless @waiter.join(KILL_GRACE)
        rescue Errno::ESRCH
        end
      end

      def stopped? = !!@stopped
      def running? = !!@waiter&.alive?

      private

      # The sizes go first, so the wrapper knows where the script and its
      # prelude end while stdin stays open
      def write_source
        @stdin.write("#{@source.bytesize} #{@prelude.bytesize}\n", @source, @prelude)
        @stdin.flush
      rescue Errno::EPIPE, IOError
        # The command ended before taking it, as when ssh can't connect. Its
        # stderr says why.
      end

      def read(stream, io)
        Thread.new do
          while (chunk = io.readpartial(16.kilobytes))
            keep(stream, chunk)
            @on_output&.call(stream, Runner.text(chunk))
          end
        rescue IOError
        ensure
          io.close unless io.closed?
        end
      end

      def keep(stream, chunk)
        room = KEEP - @output[stream].bytesize
        @truncated = true if chunk.bytesize > room
        @output[stream] << chunk.byteslice(0, room) if room > 0
      end

      def text(stream) = Runner.text(@output[stream])

      def failed
        Result.new(stdout: "", stderr: @failure, exit_status: nil, duration: 0.0, status: :failed, truncated: false)
      end

      def monotonic = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    end
  end
end
