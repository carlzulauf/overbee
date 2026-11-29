module Rbbot
  # A file's bytes, copied off a host or onto one, streamed rather than
  # kept: Runner keeps 4 MB of a script's output, and an attachment can be
  # far bigger. It runs Ruby on the host as Runner does (Runner::LAUNCH,
  # in the directory, with the same ruby), but with `ruby -e`, its stdout
  # going straight to an IO here (#download), or an IO here going to its
  # stdin (#upload, and #unpack, which unpacks a tar into a directory).
  # Over SSH that's the connection's speed.
  #
  #   transfer = Rbbot::Transfer.new(host, "/home/carl/projects/overbee")
  #   transfer.download("shot.png", to: tempfile, limit: 100.megabytes) { |bytes| ... }
  #   transfer.upload("notes/report.pdf", from: file, size: file.size)
  #   transfer.unpack("~/.cache/overbee/skills/tidy-0123456789ab", from: tar, size: tar.size)
  #   transfer.stop   # from another thread
  #
  # Each script is in #download_source, #upload_source and #unpack_source,
  # which is what a Script record of it shows.
  class Transfer
    # output is what the host's Ruby wrote to stdout, for an upload: the
    # file's absolute path
    Result = Data.define(:status, :bytes, :output, :stderr, :exit_status) do
      def success? = status == :ran && exit_status == 0
    end

    CHUNK = 64.kilobytes
    # How often, in bytes, the block hears how far it's got
    PROGRESS = 10.megabytes

    # Sends the file to stdout, if it's no bigger than the limit
    DOWNLOAD = <<~'RUBY'
      path = File.expand_path(PATH)
      abort "#{PATH} isn't a file" unless File.file?(path)
      size = File.size(path)
      shown = (size < 100_000) ? "#{size} bytes" : format("%.1f MB", size / 1_000_000.0)
      abort "#{PATH} is #{shown}, over the LIMIT_TEXT an attachment can be" if size > LIMIT
      $stdout.binmode
      File.open(path, "rb") { |file| IO.copy_stream(file, $stdout) }
    RUBY

    # Writes stdin to the file, through a temporary file beside it, which
    # becomes the file only once it's all there
    UPLOAD = <<~'RUBY'
      require "fileutils"
      path = File.expand_path(PATH)
      abort "#{PATH} is a directory" if File.directory?(path)
      FileUtils.mkdir_p(File.dirname(path))
      partial = "#{path}.rbbot-#{Process.pid}"
      begin
        $stdin.binmode
        File.open(partial, "wb") { |file| IO.copy_stream($stdin, file) }
        abort "#{PATH} came through cut short, so it wasn't written" unless File.size(partial) == SIZE
        File.rename(partial, path)
        puts path
      ensure
        File.delete(partial) if File.exist?(partial)
      end
    RUBY

    # Unpacks the tar on stdin into the directory, through a temporary
    # directory beside it, unless it's there already, as a copy of the same
    # files would be. Its files can't reach outside it.
    UNPACK = <<~'RUBY'
      require "fileutils"
      require "rubygems/package"
      require "stringio"
      path = File.expand_path(PATH)
      $stdin.binmode
      tar = $stdin.read
      unless File.directory?(path)
        abort "#{PATH} came through cut short, so it wasn't written" unless tar.bytesize == SIZE
        partial = "#{path}.rbbot-#{Process.pid}"
        begin
          FileUtils.mkdir_p(partial)
          Gem::Package::TarReader.new(StringIO.new(tar)).each do |entry|
            next unless entry.file?
            target = File.expand_path(entry.full_name, partial)
            abort "#{entry.full_name} is outside #{PATH}" unless target.start_with?("#{partial}/")
            FileUtils.mkdir_p(File.dirname(target))
            File.open(target, "wb", entry.header.mode & 0o755) { |file| file.write(entry.read.to_s) }
          end
          File.rename(partial, path)
        rescue Errno::EEXIST, Errno::ENOTEMPTY
          abort $!.message unless File.directory?(path)
        ensure
          FileUtils.rm_rf(partial)
        end
      end
      puts path
    RUBY

    attr_reader :host, :directory, :timeout

    def initialize(host, directory, timeout: Runner::TIMEOUT)
      @host = host
      @directory = directory
      @timeout = timeout
      @lock = Mutex.new
    end

    # The Ruby for each, with its path (and limit or size) written in, as
    # Ruby that reads back as the same string
    def self.download_source(path, limit:) = fill(DOWNLOAD, "PATH" => path.to_s.inspect, "LIMIT" => Integer(limit).to_s, "LIMIT_TEXT" => limit.to_fs(:human_size))
    def self.upload_source(path, size:) = fill(UPLOAD, "PATH" => path.to_s.inspect, "SIZE" => Integer(size).to_s)
    def self.unpack_source(path, size:) = fill(UNPACK, "PATH" => path.to_s.inspect, "SIZE" => Integer(size).to_s)

    def self.fill(template, values)
      template.gsub(/\b(#{values.keys.join("|")})\b/) { values.fetch(it) }
    end

    # Copies the file at path, on the host, into to, refusing one bigger
    # than limit bytes, and yielding the bytes copied as it goes
    def download(path, to:, limit:, &progress)
      run(self.class.download_source(path, limit:)) do |stdin, stdout|
        stdin.close
        copy(stdout, to, limit:, &progress)
      end
    end

    # Copies size bytes from from into the file at path, on the host
    def upload(path, from:, size:, &progress)
      feed(self.class.upload_source(path, size:), from:, &progress)
    end

    # Unpacks a tar of size bytes, from from, into the directory at path, on
    # the host, unless it's there already. Its output is the directory's
    # absolute path.
    def unpack(path, from:, size:)
      feed(self.class.unpack_source(path, size:), from:)
    end

    # Ends the copy, from any thread
    def stop(reason = :stopped)
      @lock.synchronize do
        @stopped ||= reason
        kill
      end
    end

    private

    # Runs the source with from copied to its stdin, keeping its stdout
    def feed(source, from:, &progress)
      run(source) do |stdin, stdout|
        output = Thread.new { stdout.read }
        copied = copy(from, stdin, &progress)
        stdin.close
        @output = output.value.to_s
        copied
      end
    end

    def command(source)
      host.command("sh", "-c", Runner::LAUNCH, "rbbot", directory, RbbotRuby.on(host).to_s, "-e", source)
    end

    # Starts the command, and copies in a thread, the block getting its
    # stdin and stdout and returning the bytes copied. Once the command
    # ends, the copy has Runner::READ_GRACE to finish, since a backgrounded
    # SSH ControlMaster can hold the pipes open.
    def run(source, &copying)
      return Result.new(status: @stopped, bytes: 0, output: "", stderr: "", exit_status: nil) if @stopped
      @copied = 0
      @output = +""
      stdin, child_stdin = IO.pipe.reverse
      stdout, child_stdout = IO.pipe
      stderr, child_stderr = IO.pipe
      [stdin, stdout].each(&:binmode)
      @lock.synchronize do
        @pid = Process.spawn(Host.child_env, *command(source), in: child_stdin, out: child_stdout, err: child_stderr,
          pgroup: true, unsetenv_others: true)
        kill if @stopped
      end
      [child_stdin, child_stdout, child_stderr].each(&:close)
      waiter = Process.detach(@pid)
      errors = +""
      error_reader = Thread.new do
        errors << stderr.readpartial(4096) while errors.bytesize < 64.kilobytes
      rescue IOError
        nil
      end
      worker = Thread.new do
        copying.call(stdin, stdout)
      rescue Errno::EPIPE, IOError
        nil
      end
      stop(:timed_out) unless waiter.join(timeout)
      status = waiter.value
      [stdin, stdout].each(&:close) unless worker.join(Runner::READ_GRACE)
      error_reader.join(Runner::READ_GRACE)
      Result.new(status: @stopped || :ran, bytes: @copied, output: Runner.text(@output), stderr: Runner.text(errors).strip,
        exit_status: status.exitstatus || (128 + status.termsig.to_i))
    rescue SystemCallError => e
      Result.new(status: :failed, bytes: 0, output: "", stderr: "Couldn't start #{command(source).first}: #{e.message}", exit_status: nil)
    ensure
      [stdin, stdout, stderr].each { it.close if it && !it.closed? }
    end

    # Copies from one IO to the other, yielding the total every PROGRESS
    # bytes, and stopping the copy once there's more than limit
    def copy(from, to, limit: nil)
      @copied = copied = 0
      reported = 0
      buffer = String.new(capacity: CHUNK, encoding: Encoding::BINARY)
      while !@stopped && from.read(CHUNK, buffer)
        @copied = copied += buffer.bytesize
        next stop(:too_big) if limit && copied > limit
        to.write(buffer)
        if block_given? && copied - reported >= PROGRESS
          reported = copied
          yield copied
        end
      end
      copied
    end

    def kill
      Process.kill("KILL", -@pid) if @pid
    rescue Errno::ESRCH
    end
  end
end
