module Rbbot
  module Resident
    # The client (client.rb) on the host, for one request: it's spawned as
    # Runner::Run spawns a one-off script, with the header as its argument
    # and the payload on stdin, which stays open, as closing it stops the
    # run. Its stdout is the server's frames, a line of JSON each: output
    # goes to the block as it comes, and the rest is kept, the result last.
    # Its stderr is the client's own trouble, kept for the result.
    class Run
      Result = Data.define(:stdout, :stderr, :exit_status, :duration, :status, :truncated,
        :value, :definitions, :started, :abandoned, :process) do
        def success? = status == :ran && exit_status == 0
      end

      # How long a stopped run has to end before its client's killed. The
      # process gives a run's threads a few seconds to stop.
      KILL_GRACE = 10
      # How long past the run's own timeout, which the process keeps, the
      # client's waited for
      WAIT_GRACE = 30

      attr_reader :frames, :started_at

      def initialize(host, header, payload, timeout:, on_output: nil)
        @argv = Resident.command(host, header.merge(sizes: payload.transform_values(&:bytesize)))
        @payload = payload
        @timeout = timeout
        @on_output = on_output
        @frames = []
        @output = {stdout: +"", stderr: +""}
        @client_errors = +""
        @truncated = false
        @lock = Mutex.new
      end

      def start
        @started_at = monotonic
        child_stdin, @stdin = IO.pipe
        out_reader, out_writer = IO.pipe
        err_reader, err_writer = IO.pipe
        @pid = Process.spawn(Host.child_env, *@argv, in: child_stdin, out: out_writer, err: err_writer,
          pgroup: true, unsetenv_others: true)
        [child_stdin, out_writer, err_writer].each(&:close)
        @waiter = Process.detach(@pid)
        @readers = [read_frames(out_reader), read_errors(err_reader)]
        write_payload
        self
      rescue SystemCallError => e
        @failure = "Couldn't start #{@argv.first}: #{e.message}"
        self
      end

      def close_input
        @stdin.close if @stdin && !@stdin.closed?
      end

      def wait
        return failed if @failure
        stop(:timed_out) unless @waiter.join(@timeout + WAIT_GRACE)
        status = @waiter.value
        close_input
        @readers.each { |reader| reader.join(Runner::READ_GRACE) || reader.kill }
        result(status)
      end

      # Ends the run, from any thread: the client tells the process to stop
      # it when its input closes, and is killed if it hasn't ended a while
      # after
      def stop(reason = :stopped)
        @lock.synchronize do
          return if @stopped || @failure || !@waiter&.alive?
          @stopped = reason
          close_input
        end
        Thread.new do
          Process.kill("KILL", -@pid) unless @waiter.join(KILL_GRACE)
        rescue Errno::ESRCH
        end
      end

      def stopped? = !!@stopped
      def running? = !!@waiter&.alive?

      private

      def write_payload
        @stdin.write(*@payload.values_at("source", "prelude", "server").compact)
        @stdin.flush
      rescue Errno::EPIPE, IOError
        # The client ended before taking it, as when ssh can't connect. Its
        # stderr says why.
      end

      def read_frames(io)
        Thread.new do
          io.each_line { |line| frame(line) }
        rescue IOError
        ensure
          io.close unless io.closed?
        end
      end

      def read_errors(io)
        Thread.new do
          while (chunk = io.readpartial(16.kilobytes))
            @client_errors << Runner.text(chunk) if @client_errors.bytesize < Runner::KEEP
          end
        rescue IOError
        ensure
          io.close unless io.closed?
        end
      end

      def frame(line)
        data = JSON.parse(line)
        case data["type"]
        when "stdout", "stderr"
          stream = data["type"].to_sym
          text = data["text"].to_s.tr("\0", Runner::NUL)
          keep(stream, text)
          @on_output&.call(stream, text)
          return
        when "error" then @client_errors << data["message"].to_s << "\n"
        end
        @frames << data
      rescue JSON::ParserError
        @client_errors << Runner.text(line)
      end

      def keep(stream, text)
        room = Runner::KEEP - @output[stream].bytesize
        @truncated = true if text.bytesize > room
        @output[stream] << text.byteslice(0, room).scrub if room > 0
      end

      def result(status)
        final = @frames.rfind { |frame| frame["type"] == "result" }
        stderr = @output[:stderr] + @client_errors
        if final
          Result.new(stdout: @output[:stdout], stderr:, exit_status: final["exit_status"], duration: final["duration"].to_f,
            status: (@stopped || final["status"].to_s.presence || "ran").to_sym, truncated: @truncated,
            value: final["value"], definitions: final["changes"].presence, started: started?,
            abandoned: !!final["abandoned"], process: final["process"])
        else
          Result.new(stdout: @output[:stdout], stderr:, exit_status: status.exitstatus || (128 + status.termsig.to_i),
            duration: monotonic - started_at, status: @stopped || :failed, truncated: @truncated,
            value: nil, definitions: nil, started: started?, abandoned: false, process: nil)
        end
      end

      def started? = @frames.any? { |frame| frame["type"] == "started" }

      def failed
        Result.new(stdout: "", stderr: @failure, exit_status: nil, duration: 0.0, status: :failed, truncated: false,
          value: nil, definitions: nil, started: false, abandoned: false, process: nil)
      end

      def monotonic = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    end
  end
end
