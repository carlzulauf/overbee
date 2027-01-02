# The resident Ruby process: one per chat, or per project, on a host. It
# runs every execute_ruby script of its chat, each in a thread of its own,
# all evaluated in TOPLEVEL_BINDING, so locals, instance variables, globals,
# methods, classes and loaded gems carry over from one script to the next.
# A REPL can attach to it too (attach.rb). See doc/completed/persistent-ruby.md.
#
# This file isn't part of overbee: it's run on the host, by the project's
# ruby, in its dev shell (Rbbot::Runner::LAUNCH), which client.rb starts it
# with, as
#
#   ruby server.rb BASE NAME
#
# BASE is the directory of the processes' sockets, and NAME the process's
# own (chat-29, project-7), which has its socket at BASE/NAME.sock, a JSON
# file about it at BASE/NAME.json, and a directory, BASE/NAME/, that holds
# its config (config.json, written by the client), the prelude of rbbot's
# extensions, its log, and each script it runs (scripts/<id>.rb).
#
# The socket takes JSON lines. A connection sends one request:
#
# - {"type":"run", "id", "source", "tool_call_id", "chat", "model",
#   "timeout"}: runs a script. Frames come back as it runs, {"type":"stdout"
#   or "stderr", "text"}, and then {"type":"result", ...}. A {"type":"stop"}
#   line on the same connection, or the connection closing, stops the run.
# - {"type":"attach"}, then the terminal, passed with send_io: a Pry REPL
#   on it. Then {"type":"interrupt"} and {"type":"winch"} lines, which the
#   attach program forwards.
# - {"type":"status"}, {"type":"ping"}: what the process is up to.
# - {"type":"shutdown"}: ends it.
#
# It's written for the project's ruby, whatever that is, so it needs only
# the standard library.
# Part one of booting, before anything requires a gem, as the standard
# library's json, time and the like are gems the project's bundle may lock
# at other versions: the project's bundle, when it has a Gemfile.lock, so
# Rails and the rest get the versions it locks. The gems rbbot's extensions
# need (gems.txt, a line each: name, a tab, and requirements split by
# commas) are found first, in rbbot's gem directory too, and those the
# bundle hasn't are added to the load path after it; one the bundle has at
# another version is left as the bundle has it. ENV is left as it was, so
# programs scripts start find their own bundles. What happened goes to the
# log once it's up (ExecuteBundle.messages).
module ExecuteBundle
  @messages = []
  @bundled = false

  class << self
    attr_reader :messages

    def bundled? = @bundled

    def call(dir)
      use_gem_dir
      gems = read_gems(File.join(dir, "gems.txt"))
      gemfile = gemfile_path
      gemfile ? bundle(gemfile, gems) : activate(gems)
    end

    # rbbot's gem directory ahead of the host's, as Rbbot::Extensions::GEM_DIR
    # does for one-off scripts
    def use_gem_dir
      rbbot_gems = if ENV["IN_NIX_SHELL"]
        File.writable?(Gem.dir) ? Gem.dir : Gem.user_dir
      else
        File.join(Dir.home, ".cache", "overbee", "rbbot", "gems", "#{RUBY_ENGINE}-#{RUBY_VERSION}")
      end
      Gem.paths = {"GEM_HOME" => Gem.dir, "GEM_PATH" => [rbbot_gems, *Gem.path].uniq.join(File::PATH_SEPARATOR)}
    end

    def read_gems(path)
      return [] unless File.file?(path)
      File.readlines(path, chomp: true).filter_map do |line|
        name, requirements = line.split("\t", 2)
        [name, requirements.to_s.split(",").map(&:strip).reject(&:empty?)] unless name.to_s.empty?
      end
    end

    def gemfile_path
      roots = [Dir.pwd]
      root = IO.popen(["git", "rev-parse", "--show-toplevel"], err: File::NULL, &:read).strip
      roots << root unless root.empty?
      roots.map { |dir| File.join(dir, "Gemfile") }.find { |path| File.file?("#{path}.lock") }
    rescue SystemCallError
      nil
    end

    def bundle(gemfile, gems)
      specs = specs(gems)
      env = ENV.to_h
      ENV["BUNDLE_GEMFILE"] = gemfile
      require "bundler"
      Bundler.setup
      @bundled = true
      @messages << "using the bundle at #{gemfile}"
      gems.each do |name, requirements|
        loaded = Gem.loaded_specs[name]
        next unless loaded && !Gem::Requirement.new(*requirements).satisfied_by?(loaded.version)
        @messages << "the bundle has #{name} #{loaded.version}, not #{requirements.join(", ")} as rbbot's extensions want"
      end
      specs.each { |spec| $LOAD_PATH.concat(spec.full_require_paths) unless Gem.loaded_specs.key?(spec.name) }
    rescue StandardError, LoadError => e
      @messages << "couldn't set up the bundle at #{gemfile}: #{e.class}: #{e.message}"
      activate(gems)
    ensure
      ENV.replace(env) if env
    end

    # The gems' specs and their dependencies', as rubygems finds them before
    # the bundle hides the rest
    def specs(gems)
      found = {}
      queue = gems.map { |name, requirements| Gem::Dependency.new(name, *requirements) }
      until queue.empty?
        dependency = queue.shift
        next if found.key?(dependency.name)
        spec = begin
          dependency.to_spec
        rescue Gem::MissingSpecError
          next
        end
        found[spec.name] = spec
        queue.concat(spec.runtime_dependencies)
      end
      found.values
    end

    def activate(gems)
      gems.each do |name, requirements|
        gem(name, *requirements)
      rescue LoadError => e
        @messages << "the #{name} gem wasn't activated: #{e.message}"
      end
    end
  end
end

ExecuteBundle.call(File.join(ARGV[0], ARGV[1])) if $PROGRAM_NAME == __FILE__

require "fileutils"
require "json"
require "monitor"
require "pp"
require "socket"
require "time"

# What scripts and the REPL see of the process: its runs, and helpers for
# sharing state between scripts that run at the same time. Execute.help
# lists them.
module Execute
  # How many scripts run at once. More wait their turn.
  MAX_RUNS = 8
  # How many finished runs are kept for Execute.runs
  KEEP_RUNS = 100
  # How much of a run's output it keeps, a stream
  KEEP_OUTPUT = 1_048_576
  # How much of a script's value is returned
  VALUE_LIMIT = 4_000
  # How long a stopped run's threads have after an Interrupt, and then
  # after being killed, before the process gives up on them and exits
  GRACE = 2
  # How long output a run's leftover threads write is kept for the next run
  KEEP_LEFTOVER = 65_536

  # init_rails, in a project that isn't a Rails app
  class NotRails < StandardError; end

  # Something a script mustn't do in a process it shares, as fork
  class Refused < StandardError; end

  class << self
    attr_accessor :server

    # The runs, newest first: the recent ones, and any still running
    def runs = server.runs.reverse

    # A run, by its id (overbee's script id)
    def run(id) = server.runs.find { |run| run.id == id.to_s }

    def running = runs.select(&:running?)

    # What a run defined: its new locals, instance variables of main,
    # globals, constants and methods
    def changes(id) = run(id)&.changes

    # Threads still going after the run that started them ended, as
    # {thread, run}
    def threads
      server.runs.flat_map do |run|
        next [] if run.running?
        run.group.list.select(&:alive?).map { |thread| {thread: thread, run: run.id} }
      end
    end

    # The block's value, worked out once, however many scripts ask at the
    # same time
    def once(key)
      mutex = @once_lock.synchronize { @once_mutexes[key] ||= Mutex.new }
      mutex.synchronize do
        return @once_values[key] if @once_values.key?(key)
        @once_values[key] = yield
      end
    end

    # Forgets what once worked out for key, so the next call works it out again
    def forget_once(key)
      @once_lock.synchronize { @once_values.delete(key) }
    end

    # A mutex by name, which parallel scripts can share
    def lock(name, &block)
      mutex = @once_lock.synchronize { @locks[name] ||= Mutex.new }
      block ? mutex.synchronize(&block) : mutex
    end

    # A thread-safe Hash for scripts to share things in: a Concurrent::Map
    # when concurrent-ruby's there, as it is with ActiveSupport
    def shared
      @shared ||= begin
        require "concurrent/map"
        Concurrent::Map.new
      rescue LoadError
        SharedHash.new
      end
    end

    # Lets something a script kept go, so its memory can be freed: a local
    # is set to nil, and an instance variable of main or a global removed
    # (a global is set to nil, as it can't be)
    def forget(name)
      name = name.to_s
      if name.start_with?("$")
        TOPLEVEL_BINDING.eval("#{name} = nil") if global_variables.include?(name.to_sym)
      elsif name.start_with?("@")
        main = TOPLEVEL_BINDING.receiver
        main.remove_instance_variable(name) if main.instance_variable_defined?(name)
      elsif TOPLEVEL_BINDING.local_variable_defined?(name)
        TOPLEVEL_BINDING.local_variable_set(name, nil)
      end
      nil
    end

    # Boots the project's Rails app in the process, once: its
    # config/environment.rb, in its directory or at its git root. Each run
    # is wrapped in the app's reloader after, so connections go back to the
    # pool and code reloads.
    def init_rails
      return @rails if @rails
      @rails_lock.synchronize do
        return @rails if @rails
        environment = rails_environment or raise NotRails, "There's no config/environment.rb in #{Dir.pwd} or its git root."
        boot_rails(environment)
        unless defined?(::Rails) && ::Rails.respond_to?(:application) && ::Rails.application
          raise NotRails, "#{environment} didn't define a Rails application."
        end
        @rails = ::Rails.application
      end
    end

    attr_reader :rails

    # Runs the block in the Rails app's reloader, once there's an app
    def wrap(&block)
      @rails ? @rails.reloader.wrap(&block) : yield
    end

    def started_at = server.started_at

    # Seconds since the last script ran, or the REPL did anything
    def idle_for = server.idle_for

    # The process's resident memory, in bytes
    def memory = Execute.resident_memory

    # Keeps the process from ending itself once it's been idle for a while.
    # It still ends when it's stopped or restarted, or overbee restarts.
    def preserve!
      server.preserve!
      "The process won't end itself when it's idle now."
    end

    def preserved? = server.preserved?

    # Ends the process, once the run that asks has returned. The next script
    # or REPL starts a fresh one.
    def restart
      server.restart_after(Fiber[:execute_run])
      "The process ends once this script returns, and the next one starts afresh."
    end

    # Prints each run's source and output as it runs, until Ctrl-C
    def watch
      queue = server.subscribe
      out = $stdout
      loop do
        event, run, *rest = queue.pop
        case event
        when :start
          out.puts "\e[1m── run #{run.id}#{" (#{run.model})" if run.model} ──\e[0m", run.source.chomp
          out.puts "\e[2m── output ──\e[0m"
        when :output then out.write(rest.last)
        when :end then out.puts "\e[2m── #{run.status}, exit #{run.exit_status.inspect}, #{run.duration.round(2)}s ──\e[0m"
        end
      end
    rescue Interrupt
      nil
    ensure
      server.unsubscribe(queue) if queue
    end

    def help
      <<~TEXT
        Execute.runs              recent runs, newest first (Execute.run(id) for one)
        Execute.running           the runs going now
        Execute.watch             print runs and their output as they happen, until Ctrl-C
        Execute.changes(id)       what a run defined
        Execute.threads           threads left running after their run ended
        Execute.once(:key) { }    work something out once, however many scripts ask
        Execute.lock(:name) { }   a named mutex
        Execute.shared            a thread-safe Hash
        Execute.forget(:name)     let a local, @ivar or $global go
        Execute.init_rails        boot the project's Rails app here
        Execute.idle_for, Execute.started_at, Execute.memory
        Execute.restart           end this process; the next script starts a fresh one
        Execute.preserve!         keep this process from ending itself when it's idle
      TEXT
    end

    # The guards (see Spawning) are off in the block, for code that's trusted
    def unguarded
      was = Fiber[:execute_unguarded]
      Fiber[:execute_unguarded] = true
      yield
    ensure
      Fiber[:execute_unguarded] = was
    end

    # Whether the code running is a script's, which the guards apply to
    def in_run? = !Fiber[:execute_run].nil? && !Fiber[:execute_unguarded]

    def in_repl? = !!Fiber[:execute_repl]

    # An exception as ruby prints one, and its causes, with the backtrace
    # from the script on, leaving out this file's frames
    def describe(error)
      frames = Array(error.backtrace).reject { |frame| frame.start_with?(__FILE__) }
      text = "#{frames.first || "(script)"}: #{error.message} (#{error.class})\n"
      frames.drop(1).each { |frame| text << "\tfrom #{frame}\n" }
      text << describe(error.cause).gsub(/^/, "  ") if error.cause && error.cause != error
      text
    end

    def resident_memory
      File.read("/proc/self/status")[/^VmRSS:\s+(\d+)/, 1].to_i * 1024
    rescue SystemCallError
      `ps -o rss= -p #{Process.pid}`.to_i * 1024
    end

    def setup
      @once_lock = Mutex.new
      @once_mutexes = {}
      @once_values = {}
      @locks = {}
      @rails_lock = Monitor.new
    end

    private

    # In a thread of its own, outside any run, so the threads the app starts
    # aren't the run's, and aren't stopped with it
    def boot_rails(environment)
      go = Queue.new
      thread = Thread.new do
        go.pop
        Thread.current.report_on_exception = false
        Fiber[:execute_run] = nil
        Fiber[:execute_unguarded] = true
        # Room in the pool for every script running at once, where the
        # app's database.yml asks
        ENV["RAILS_MAX_THREADS"] ||= (MAX_RUNS + 2).to_s
        require environment
      end
      ThreadGroup::Default.add(thread)
      go << true
      thread.value
    end

    def rails_environment
      roots = [Dir.pwd]
      root = git_root
      roots << root if root
      roots.map { |dir| File.join(dir, "config", "environment.rb") }.find { |path| File.file?(path) }
    end

    def git_root
      root = IO.popen(["git", "rev-parse", "--show-toplevel"], err: File::NULL, &:read).strip
      root unless root.empty?
    rescue SystemCallError
      nil
    end
  end

  # Execute.shared without concurrent-ruby: a Hash, locked
  class SharedHash
    def initialize
      @hash = {}
      @lock = Mutex.new
    end

    def method_missing(name, *args, &block)
      return super unless @hash.respond_to?(name)
      @lock.synchronize { @hash.public_send(name, *args, &block) }
    end

    def respond_to_missing?(name, include_private = false) = @hash.respond_to?(name) || super

    def compute_if_absent(key)
      @lock.synchronize { @hash.key?(key) ? @hash[key] : (@hash[key] = yield) }
    end
  end

  # $stdout, $stderr, STDOUT and STDERR, once the process is up: each
  # writes to the stream of whoever's writing, which the fiber's storage
  # says (Fiber[:execute_io], which threads a script starts inherit): the
  # script's run, the REPL's terminal, or else the process's log.
  class Stream
    attr_reader :name

    def initialize(name, fallback)
      @name = name
      @fallback = fallback
    end

    def target
      io = Fiber[:execute_io]
      (io && io[@name]) || @fallback
    end

    def write(*strings) = deliver(:write, *strings)
    def print(*args) = deliver(:print, *args)
    def puts(*args) = deliver(:puts, *args)
    def printf(*args) = deliver(:printf, *args)
    def putc(char) = deliver(:putc, char)

    def <<(string)
      write(string)
      self
    end

    def flush
      target.flush if target.respond_to?(:flush)
      self
    rescue IOError, SystemCallError
      self
    end

    def sync = true

    def sync=(_value)
    end

    def fsync = flush
    def fileno = target.respond_to?(:fileno) ? target.fileno : nil
    def to_io = target.respond_to?(:to_io) ? target.to_io : @fallback
    def tty? = target.respond_to?(:tty?) && target.tty?
    alias_method :isatty, :tty?
    def closed? = false
    def external_encoding = Encoding::UTF_8

    def method_missing(name, *args, &block)
      target.respond_to?(name) ? target.public_send(name, *args, &block) : super
    end

    def respond_to_missing?(name, include_private = false) = target.respond_to?(name) || super

    def inspect = "#<Execute::Stream #{@name}>"

    private

    # Once a run's pipes have closed, what its threads write goes to the log
    def deliver(method, *args)
      target.public_send(method, *args)
    rescue IOError, Errno::EPIPE
      @fallback.public_send(method, *args)
    end
  end

  # The locals, instance variables of main, globals, constants and methods
  # of the process at one time, to tell what a script added
  Snapshot = Struct.new(:locals, :ivars, :globals, :constants, :methods) do
    def self.take
      main = TOPLEVEL_BINDING.receiver
      new(TOPLEVEL_BINDING.local_variables, main.instance_variables, global_variables, Object.constants,
        Object.private_instance_methods(false) + Object.public_instance_methods(false))
    end

    # What's in other but wasn't here, as {"locals" => [...], ...}, without
    # the kinds that have nothing
    def added(other)
      members.each_with_object({}) do |kind, changes|
        names = (other[kind] - self[kind]).map(&:to_s).sort
        changes[kind.to_s] = names unless names.empty?
      end
    end
  end

  # One script's run. Its output goes through two pipes, one a stream,
  # which its Ruby writes to (through Stream) and its child processes are
  # given, so the two come out in the order they were written. A thread a
  # stream reads them on sends them to the client until the run ends, and
  # keeps what comes after for the next run to pass on.
  class Run
    attr_reader :id, :source, :path, :tool_call_id, :chat, :model, :status, :exit_status, :value, :changes,
      :error, :group, :started_at, :ended_at, :queued_at, :pgroups

    def initialize(server, message, frames)
      @server = server
      @frames = frames
      @id = (message["id"] || server.next_id).to_s
      @source = message["source"].to_s
      @tool_call_id = message["tool_call_id"]
      @chat = message["chat"]
      @model = message["model"]
      @timeout = (message["timeout"] || 180).to_f
      @status = "queued"
      @queued_at = Time.now
      @group = ThreadGroup.new
      @pgroups = []
      @lock = Monitor.new
      @output = {stdout: +"", stderr: +""}
      @leftover = +""
      @carry = {stdout: +"".b, stderr: +"".b}
      @path = File.join(server.scripts_dir, "#{@id.gsub(/[^\w.-]/, "_")}.rb")
    end

    def running? = %w[queued running].include?(@status)
    def stopping? = !!@stop_reason
    def abandoned? = !!@abandoned
    def output = @output[:stdout]
    def errors = @output[:stderr]
    def threads = @group.list
    def duration = @started_at ? (@ended_at || Time.now) - @started_at : 0.0

    def inspect
      "#<Execute::Run #{@id} #{@status}#{" exit #{@exit_status}" if @exit_status} #{@source.lines.first.to_s.strip.inspect[0, 60]}>"
    end

    # Runs the script, returning once it's ended, and has been stopped if it
    # didn't end in time
    def execute
      @started_at = Time.now
      if @stop_reason
        @status = @stop_reason.to_s
        return
      end
      @status = "running"
      File.write(@path, @source)
      open_pipes
      before = Snapshot.take
      @server.publish(:start, self)
      pending = @lock.synchronize do
        @thread = start_thread
        @stop_reason
      end
      Thread.new { halt } if pending
      wait
      @changes = before.added(Snapshot.take)
      drain
      @ended_at = Time.now
      @status = @stop_reason ? @stop_reason.to_s : "ran"
      @server.publish(:end, self)
    end

    def result
      {type: "result", id: @id, status: @status, exit_status: @exit_status, value: @value, error: @error,
       changes: @changes, duration: duration, abandoned: abandoned?, process: @server.status}
    end

    # Stops the run, from any thread: an Interrupt in each of its threads,
    # and TERM to its child processes, then killing what's left, and, as a
    # last resort, the process
    def stop(reason = :stopped)
      started = @lock.synchronize do
        return if @stop_reason || !running?
        @stop_reason = reason
        @thread
      end
      halt if started
    end

    # An Interrupt in each of the run's threads, and TERM to its children,
    # then killing what's left, and, failing that, giving up on the process
    def halt
      interrupt
      return if wait_for_threads(GRACE)
      kill
      return if wait_for_threads(GRACE)
      @abandoned = true
      @server.abandon(self)
    end

    # A child process the script started in a process group of its own
    def track(pid)
      @lock.synchronize { @pgroups << pid }
    end

    # The streams a script's child processes write to: its pipes while it
    # runs, and the process's log once they're closed
    def child_io(stream)
      io = @writers && @writers[stream]
      (io && !io.closed?) ? io : nil
    end

    # Output written once the run had ended, which the next run passes on,
    # taking it
    def take_leftover
      @lock.synchronize do
        text = @leftover
        @leftover = +""
        text
      end
    end

    # Whether the run's over and nothing it started is left, so its pipes
    # can close
    def settled?
      !running? && @group.list.none?(&:alive?) && @pgroups.none? { |pid| alive?(pid) }
    end

    def close_pipes
      @writers&.each_value { |io| io.close unless io.closed? }
    end

    def pipes_open? = @writers&.values&.any? { |io| !io.closed? }

    def kill_children(signal = "KILL")
      @pgroups.each do |pid|
        Process.kill(signal, -pid)
      rescue SystemCallError
        nil
      end
    end

    private

    # Until the script's thread ends, stopping it once its time's up. A run
    # whose threads wouldn't die is given up on.
    def wait
      deadline = monotonic + @timeout
      until @thread.join(0.1)
        break if @abandoned
        Thread.new { stop(:timed_out) } if !@stop_reason && monotonic > deadline
      end
    end

    def monotonic = Process.clock_gettime(Process::CLOCK_MONOTONIC)

    # The thread's held until it's in the run's ThreadGroup, so threads it
    # starts are in it too
    def start_thread
      go = Queue.new
      thread = Thread.new do
        Thread.current.report_on_exception = false
        go.pop
        evaluate
      end
      @group.add(thread)
      go << true
      thread
    end

    def evaluate
      Thread.current.name = "execute-run-#{@id}"
      Thread.current.report_on_exception = false
      Fiber[:execute_run] = self
      Fiber[:execute_io] = {stdout: @writers[:stdout], stderr: @writers[:stderr]}
      value = Execute.wrap { TOPLEVEL_BINDING.eval(@source, @path, 1) }
      @exit_status = 0
      @value = inspect_value(value)
    rescue SystemExit => e
      @exit_status = e.status
    rescue Interrupt => e
      @exit_status = 130
      report(e) unless @stop_reason
    rescue Exception => e # rubocop:disable Lint/RescueException
      @exit_status = 1
      report(e)
    ensure
      @exit_status ||= 1
    end

    # An exception as ruby prints one, without this file's frames
    def report(error)
      @error = "#{error.class}: #{error.message}"[0, 1_000]
      @writers[:stderr].write(Execute.describe(error))
    rescue IOError
      nil
    end

    def inspect_value(value)
      return if value.nil?
      text = value.pretty_inspect.chomp
      (text.length > VALUE_LIMIT) ? "#{text[0, VALUE_LIMIT]}… (#{text.length} characters)" : text
    rescue Exception => e # rubocop:disable Lint/RescueException
      "#<#{value.class} (inspect raised #{e.class}: #{e.message})>"
    end

    def open_pipes
      @readers = {}
      @writers = {}
      %i[stdout stderr].each do |stream|
        @readers[stream], @writers[stream] = IO.pipe
        @writers[stream].sync = true
        @readers[stream].binmode
        start_pump(stream)
      end
    end

    # Reads a stream until every writer's gone, which is when the run's
    # over and nothing it started is left (see Server#reap)
    def start_pump(stream)
      reader = @readers[stream]
      Thread.new do
        Thread.current.name = "execute-pump-#{@id}-#{stream}"
        Thread.current.report_on_exception = false
        loop do
          reader.wait_readable
          eof = @lock.synchronize do
            chunk = reader.read_nonblock(65_536, exception: false)
            deliver(stream, chunk) if chunk.is_a?(String)
            chunk.nil?
          end
          break if eof
        end
      rescue IOError
        nil
      ensure
        reader.close unless reader.closed?
      end
    end

    # Takes what's waiting in the pipes, as the script's ended, so output
    # written after goes to the leftovers
    def drain
      @lock.synchronize do
        @readers.each do |stream, reader|
          loop do
            chunk = reader.read_nonblock(65_536, exception: false)
            break unless chunk.is_a?(String)
            deliver(stream, chunk)
          rescue IOError
            break
          end
        end
        @drained = true
      end
    end

    def deliver(stream, bytes)
      text = utf8(stream, bytes)
      return if text.empty?
      if @drained
        keep_leftover(stream, text)
      else
        keep(stream, text)
        @frames.frame(type: stream, text: text)
      end
      @server.publish(:output, self, stream, text)
    end

    def keep(stream, text)
      room = KEEP_OUTPUT - @output[stream].bytesize
      @output[stream] << text.byteslice(0, room).scrub if room > 0
    end

    def keep_leftover(stream, text)
      @server.log.write(text)
      room = KEEP_LEFTOVER - @leftover.bytesize
      @leftover << text.byteslice(0, room).scrub if room > 0
    end

    # Bytes as UTF-8, keeping a character split between two reads for the
    # next
    def utf8(stream, bytes)
      data = @carry[stream] + bytes.b
      @carry[stream] = +"".b
      text = data.dup.force_encoding(Encoding::UTF_8)
      return text if text.valid_encoding?
      1.upto(3) do |cut|
        head = data.byteslice(0, data.bytesize - cut).force_encoding(Encoding::UTF_8)
        next unless head.valid_encoding?
        @carry[stream] = data.byteslice(-cut, cut)
        return head
      end
      text.scrub
    end

    def interrupt
      @group.list.each { |thread| thread.raise(Interrupt, "The script was stopped") if thread.alive? }
      kill_children("TERM")
    end

    def kill
      @group.list.each(&:kill)
      kill_children("KILL")
    end

    def wait_for_threads(seconds)
      deadline = Time.now + seconds
      @group.list.each { |thread| thread.join([deadline - Time.now, 0].max) }
      @group.list.none?(&:alive?)
    end

    def alive?(pid)
      Process.kill(0, -pid)
      true
    rescue SystemCallError
      false
    end
  end

  # Frames to a connection, a line of JSON each, one at a time
  class Frames
    def initialize(connection)
      @connection = connection
      @lock = Mutex.new
    end

    def frame(data)
      @lock.synchronize { @connection.write(JSON.generate(data), "\n") }
    rescue IOError, SystemCallError
      nil
    end
  end

  # Turns for runs: MAX_RUNS at a time
  class Slots
    def initialize(size)
      @size = size
      @used = 0
      @lock = Mutex.new
      @free = ConditionVariable.new
    end

    def hold(run)
      held = @lock.synchronize do
        @free.wait(@lock, 1) while @used >= @size && !run.stopping?
        @used += 1
      end
      yield
    ensure
      if held
        @lock.synchronize do
          @used -= 1
          @free.signal
        end
      end
    end
  end

  # What scripts mustn't do in a process they share, each refused with what
  # to do instead, and what's wrapped so a script's child processes write to
  # its output. Prepended to Kernel, Process, Dir, Signal and IO.
  module Spawning
    # Kernel#spawn and Process.spawn's arguments, with the run's (or the
    # REPL's) streams for the child's, unless the caller gave its own, and a
    # process group of its own in a run, which stopping the run kills
    def self.prepare(args, options, out: true, err: true, input: false)
      io = Fiber[:execute_io] or return [args, options]
      args = args.dup
      options = options.dup
      options = args.pop.merge(options) if args.size > 1 && args.last.is_a?(Hash)
      keys = options.keys.flat_map { |key| Array(key) }
      options[:out] = io[:stdout] if out && child_io?(io[:stdout]) && !redirected?(keys, :out, 1, :stdout)
      options[:err] = io[:stderr] if err && child_io?(io[:stderr]) && !redirected?(keys, :err, 2, :stderr)
      options[:in] = io[:stdin] if input && io[:stdin] && !redirected?(keys, :in, 0, :stdin)
      if Fiber[:execute_run] && !options.key?(:pgroup) && !options.key?(:new_pgroup)
        options[:pgroup] = true
      end
      [args, options]
    end

    def self.child_io?(io) = io.is_a?(IO) && !io.closed?

    def self.redirected?(keys, symbol, number, stream)
      keys.any? { |key| key == symbol || key == number || (key.is_a?(Stream) && key.name == stream) || (key.is_a?(IO) && !key.closed? && key.fileno == number) }
    end

    def self.track(pid, options)
      run = Fiber[:execute_run]
      run.track(pid) if run && pid && options[:pgroup] == true
      pid
    end

    def self.refuse(what, instead)
      raise Refused, "#{what} isn't allowed here: every script in this chat shares one Ruby process. #{instead}"
    end

    # Kernel's, as instance methods and as Kernel's own
    module KernelMethods
      def spawn(*args, **options)
        args, options = Spawning.prepare(args, options, input: Execute.in_repl?)
        Spawning.track(super, options)
      end

      def system(*args, exception: false, **options)
        return super unless Fiber[:execute_io]
        args, options = Spawning.prepare(args, options, input: Execute.in_repl?)
        begin
          pid = Process.spawn(*args, **options)
        rescue SystemCallError
          raise if exception
          return nil
        end
        _, status = Process.wait2(pid)
        return true if status.success?
        raise "Command failed with #{status}: #{args.flatten.join(" ")}" if exception
        false
      end

      def `(command)
        return super unless Fiber[:execute_io]
        IO.popen(command, &:read)
      end

      def exec(*)
        Spawning.refuse("exec", "It would replace the process. Use system or spawn.") if Execute.in_run? || Execute.in_repl?
        super
      end

      def trap(*)
        Spawning.refuse("Signal.trap", "Signals reach the whole process.") if Execute.in_run?
        super
      end
    end

    module ProcessMethods
      def spawn(*args, **options)
        args, options = Spawning.prepare(args, options, input: Execute.in_repl?)
        Spawning.track(super, options)
      end

      def _fork
        if Execute.in_run? || Execute.in_repl?
          Spawning.refuse("fork", "A forked child would get only one of the process's threads, which may hold locks the others had. Use spawn or system to start another program, or Thread for concurrency.")
        end
        super
      end

      def exec(*)
        Spawning.refuse("exec", "It would replace the process. Use system or spawn.") if Execute.in_run? || Execute.in_repl?
        super
      end
    end

    module IOMethods
      def popen(*args, **options, &block)
        args, options = Spawning.prepare(args, options, out: false)
        unless block
          io = super(*args, **options)
          Spawning.track(io.pid, options) if io
          return io
        end
        super do |io|
          Spawning.track(io.pid, options)
          block.call(io)
        end
      end
    end

    module DirMethods
      def chdir(*)
        if Execute.in_run?
          Spawning.refuse("Dir.chdir", "It would change the directory of every script running. Use chdir: with system, spawn or Open3, or absolute paths.")
        end
        super
      end
    end

    module SignalMethods
      def trap(*)
        Spawning.refuse("Signal.trap", "Signals reach the whole process.") if Execute.in_run?
        super
      end
    end

    # Changing ENV changes it for every script, so a script's told, once
    module EnvMethods
      %i[[]= store delete update merge! replace clear].each do |name|
        define_method(name) do |*args, &block|
          run = Fiber[:execute_run]
          if run && Execute.in_run? && !Thread.current[:execute_env_warned]
            Thread.current[:execute_env_warned] = true
            warn "rbbot: ENV is shared by every script in this process, so this change is theirs too. Pass env to system or spawn instead."
          end
          super(*args, &block)
        end
      end
    end

    def self.install
      Kernel.prepend(KernelMethods)
      Kernel.singleton_class.prepend(KernelMethods)
      Process.singleton_class.prepend(ProcessMethods)
      IO.singleton_class.prepend(IOMethods)
      Dir.singleton_class.prepend(DirMethods)
      Signal.singleton_class.prepend(SignalMethods)
      ENV.singleton_class.prepend(EnvMethods)
    end
  end

  # The process: its socket, its runs and its REPL
  class Server
    attr_reader :name, :base, :dir, :scripts_dir, :started_at, :log, :config

    def initialize(base, name)
      @base = base
      @name = name
      @dir = File.join(base, name)
      @scripts_dir = File.join(@dir, "scripts")
      @config = JSON.parse(File.read(File.join(@dir, "config.json")))
      @started_at = Time.now
      @last_activity = monotonic
      @runs = []
      @runs_lock = Mutex.new
      @sequence = 0
      @scripts = 0
      @slots = Slots.new((@config["max_runs"] || MAX_RUNS).to_i)
      @subscribers = []
      @log = $stderr
    end

    def socket_path = File.join(@base, "#{@name}.sock")
    def info_path = File.join(@base, "#{@name}.json")

    def boot
      FileUtils.mkdir_p(@scripts_dir)
      trap("HUP", "IGNORE")
      trap("TERM") { Thread.new { shutdown } }
      export_chat
      Boot.new(self).call
      install_streams
      Spawning.install
      listen
    end

    # Which chat the process's scripts are for, and on which overbee, for
    # them and what they run: bin/deploy_from_chat wakes the chat with them
    # once its deploy's done. Neither's a secret.
    def export_chat
      ENV["OVERBEE_CHAT_ID"] = @config["chat"].to_s if @config["chat"]
      ENV["OVERBEE_INSTANCE"] = @config["instance"].to_s if @config["instance"]
    end

    def runs = @runs_lock.synchronize { @runs.dup }

    def next_id = @runs_lock.synchronize { "r#{@sequence += 1}" }

    def idle_for = monotonic - @last_activity
    def touch = @last_activity = monotonic

    def status
      {type: "status", name: @name, pid: Process.pid, started_at: @started_at.iso8601(3), ruby: RUBY_DESCRIPTION,
       scripts: @scripts, running: runs.count(&:running?), repl: !!@repl&.alive?, idle_for: idle_for.round,
       memory: Execute.resident_memory, chat: @config["chat"], project: @config["project"]}
    end

    def publish(*event)
      @runs_lock.synchronize { @subscribers.dup }.each { |queue| queue << event }
    end

    def subscribe
      queue = Queue.new
      @runs_lock.synchronize { @subscribers << queue }
      queue
    end

    def unsubscribe(queue)
      @runs_lock.synchronize { @subscribers.delete(queue) }
    end

    def repl_thread=(thread)
      @repl = thread
    end

    def repl_attached? = !!@repl&.alive?

    # Whether Execute.preserve! was called, which keeps the process from
    # ending itself once it's idle
    def preserved? = !!@preserved

    def preserve! = @preserved = true

    def restart_after(run)
      if run
        @restart_after = run
      else
        Thread.new { shutdown }
      end
    end

    # A run whose threads wouldn't die: the process goes, so the next
    # script gets a fresh one
    def abandon(run)
      @log.puts "[execute] run #{run.id}'s threads wouldn't stop, so the process ends"
      @abandoned = run
    end

    def shutdown
      return if @shutting_down
      @shutting_down = true
      @log.puts "[execute] shutting down"
      runs.each { |run| run.kill_children("TERM") }
      cleanup
      Process.exit!(0)
    end

    private

    def install_streams
      @log = $stderr
      @log.sync = true
      $stdout.sync = true
      out = Stream.new(:stdout, $stdout)
      err = Stream.new(:stderr, $stderr)
      $stdout = out
      $stderr = err
      Object.send(:remove_const, :STDOUT)
      Object.send(:remove_const, :STDERR)
      Object.const_set(:STDOUT, out)
      Object.const_set(:STDERR, err)
      # A script that sets $stdout or $stderr sets its own, as its threads
      # see them, rather than every script's
      {stdout: out, stderr: err}.each do |stream, proxy|
        trace_var(:"$#{stream}") { |value| redirect(stream, proxy, value) }
      end
    end

    # A script's `$stdout = StringIO.new`, say, sets where its fiber's output
    # goes, and $stdout goes back to the proxy. Setting it back to what it
    # was, the proxy, puts back the script's own stream.
    def redirect(stream, proxy, value)
      return if Thread.current[:execute_redirecting]
      io = Fiber[:execute_io] or return
      original = (Fiber[:execute_original_io] ||= io)
      Fiber[:execute_io] = io.merge(stream => value.equal?(proxy) ? original[stream] : value)
      return if value.equal?(proxy)
      begin
        Thread.current[:execute_redirecting] = true
        (stream == :stdout) ? ($stdout = proxy) : ($stderr = proxy)
      ensure
        Thread.current[:execute_redirecting] = false
      end
    end

    def listen
      FileUtils.rm_f(socket_path)
      @listener = UNIXServer.new(socket_path)
      File.chmod(0o600, socket_path)
      File.write(info_path, JSON.generate(status.merge(socket: socket_path, directory: Dir.pwd)))
      @log.puts "[execute] #{@name} listening on #{socket_path}, pid #{Process.pid}"
      Thread.new { housekeep }
      loop do
        connection = @listener.accept
        Thread.new(connection) { |client| serve(client) }
      end
    rescue IOError
      nil
    end

    def serve(connection)
      Thread.current.report_on_exception = false
      line = connection.gets or return
      message = JSON.parse(line)
      frames = Frames.new(connection)
      case message["type"]
      when "run" then run(connection, frames, message)
      when "status", "ping" then frames.frame(status)
      when "attach" then Repl.new(self, connection, frames, message["term"]).call
      when "shutdown"
        frames.frame(type: "ok")
        connection.close
        shutdown
      else frames.frame(type: "error", message: "unknown request #{message["type"].inspect}")
      end
    rescue JSON::ParserError => e
      frames&.frame(type: "error", message: "the request isn't JSON: #{e.message}")
    rescue => e
      @log.puts "[execute] #{e.class}: #{e.message}\n#{e.backtrace.first(5).join("\n")}"
    ensure
      connection.close unless connection.closed?
    end

    def run(connection, frames, message)
      run = Run.new(self, message, frames)
      add(run)
      touch
      pass_leftovers(frames)
      watch_connection(connection, run)
      @slots.hold(run) { run.execute }
      @runs_lock.synchronize { @scripts += 1 }
      touch
      frames.frame(run.result)
      after_run(run)
    end

    # The connection's other lines: a stop, or its end, which stops the run
    def watch_connection(connection, run)
      Thread.new do
        Thread.current.report_on_exception = false
        while (line = connection.gets)
          run.stop(:stopped) if JSON.parse(line)["type"] == "stop"
        end
        run.stop(:stopped)
      rescue IOError, SystemCallError, JSON::ParserError
        run.stop(:stopped)
      end
    end

    def after_run(run)
      if @abandoned || @restart_after.equal?(run)
        Thread.new do
          sleep 0.2
          shutdown
        end
      end
    end

    def add(run)
      @runs_lock.synchronize do
        @runs << run
        finished = @runs.reject(&:running?)
        excess = finished.size - KEEP_RUNS
        @runs -= finished.first(excess) if excess > 0
      end
    end

    # What earlier runs' threads wrote after their runs ended, under a
    # heading for each, before the new run's own output
    def pass_leftovers(frames)
      runs.each do |run|
        next if run.running?
        text = run.take_leftover
        next if text.empty?
        frames.frame(type: "stdout", text: "[output from run #{run.id}'s threads, after it ended]\n#{text.chomp}\n[end of run #{run.id}'s output]\n")
      end
    end

    # Every few seconds: closing the pipes of runs that have settled, and
    # ending the process once it's been idle too long. A short idle limit
    # (a spec's) is checked more often, so it's noticed soon after.
    def housekeep
      Thread.current.name = "execute-housekeeping"
      idle_limit = (@config["idle_timeout"] || 3600).to_f
      interval = [5, idle_limit / 4].min
      loop do
        sleep interval
        runs.each { |run| run.close_pipes if run.pipes_open? && run.settled? }
        busy = runs.any?(&:running?) || repl_attached?
        touch if busy
        if !busy && !preserved? && idle_for > idle_limit
          @log.puts "[execute] idle for #{idle_for.round}s, so ending"
          shutdown
        end
      end
    rescue => e
      @log.puts "[execute] housekeeping failed: #{e.class}: #{e.message}"
      retry
    end

    def cleanup
      File.delete(socket_path) if File.exist?(socket_path) && @listener
      File.delete(info_path) if File.exist?(info_path)
    rescue SystemCallError
      nil
    end

    def monotonic = Process.clock_gettime(Process::CLOCK_MONOTONIC)
  end

  # Getting the process ready before it takes scripts, once the bundle's
  # set up (ExecuteBundle): rbbot's extensions, the prelude
  class Boot
    def initialize(server)
      @server = server
      @log = server.log
    end

    def call
      ExecuteBundle.messages.each { |message| @log.puts "[execute] #{message}" }
      prelude
    end

    private

    def prelude
      path = File.join(@server.dir, "prelude.rb")
      return unless File.file?(path)
      TOPLEVEL_BINDING.eval(File.read(path), path, 1)
    rescue Exception => e # rubocop:disable Lint/RescueException
      @log.puts "[execute] rbbot's extensions failed: #{e.class}: #{e.message}"
    end
  end

  # A Pry REPL on a terminal the attach program passed over the socket. One
  # at a time.
  class Repl
    # A terminal that says nothing of its type is taken for this
    DEFAULT_TERM = "xterm-256color"

    # term is the attaching terminal's TERM
    def initialize(server, connection, frames, term = nil)
      @server = server
      @connection = connection
      @frames = frames
      @term = term
    end

    def call
      if @server.repl_attached?
        @frames.frame(type: "error", message: "A REPL is attached to this process already.")
        return
      end
      # Asked for only now, as a byte read with the request's line would
      # lose the descriptor that comes with it
      @frames.frame(type: "send_terminal")
      terminal = @connection.recv_io(IO, "r+")
      @frames.frame(type: "attached", status: @server.status)
      thread = Thread.new { start(terminal) }
      @server.repl_thread = thread
      control(thread)
      thread.join
      @frames.frame(type: "detached")
    ensure
      terminal&.close
    end

    private

    def start(terminal)
      Thread.current.name = "execute-repl"
      Thread.current.report_on_exception = false
      Fiber[:execute_repl] = true
      Fiber[:execute_io] = {stdout: terminal, stderr: terminal, stdin: terminal}
      adopt_term(terminal)
      Execute.unguarded { load_pry }
      use_reline(terminal)
      terminal.puts "Ruby #{RUBY_VERSION}, #{@server.name}'s process (pid #{Process.pid}). Execute.help for what's here; exit to detach, exit! to end the process."
      Pry.config.history_file = File.join(@server.dir, "pry_history")
      Pry.start(TOPLEVEL_BINDING, input: Reline, output: terminal)
    rescue LoadError => e
      terminal.puts "There's no Pry here (#{e.message}), so it's IRB."
      start_irb(terminal)
    rescue Exception => e # rubocop:disable Lint/RescueException
      terminal.puts "The REPL failed: #{e.class}: #{e.message}"
    end

    # From rbbot's gem directory, which is on the gem path (see
    # ExecuteBundle.use_gem_dir)
    def load_pry
      require "pry"
    end

    # A process started over SSH, without a terminal, has TERM=dumb, or
    # none, so Reline would edit no lines (no history, no completion, the
    # arrow keys' escapes printed) and Pry would show no colour. The REPL's
    # terminal is a real one, so the process takes its TERM, as a process
    # started here has xterm-256color already. Before Pry and Reline load,
    # as both read it then.
    def adopt_term(terminal)
      return unless terminal.tty? && dumb_term?(ENV["TERM"])
      ENV["TERM"] = dumb_term?(@term) ? DEFAULT_TERM : @term
    end

    def dumb_term?(term) = term.nil? || term.empty? || term == "dumb"

    # Reline on the terminal. Its line editing is chosen once, as it loads,
    # so if it loaded while TERM was dumb (a script required it, say) it's
    # made the terminal's now.
    def use_reline(terminal)
      require "reline"
      if Reline::IOGate.dumb? && !dumb_term?(ENV["TERM"])
        require "reline/io/ansi"
        Reline.send(:remove_const, :IOGate)
        Reline.const_set(:IOGate, Reline::ANSI.new)
        config = Reline.core.config
        Reline::IOGate.set_default_key_bindings(config) if config.loaded?
      end
      Reline.input = terminal
      Reline.output = terminal
    end

    def start_irb(terminal)
      require "irb"
      use_reline(terminal)
      IRB.setup(nil, argv: [])
      IRB.conf[:USE_PAGER] = false
      # IRB goes by STDIN, the process's, not the REPL's terminal: it picks
      # no prompt as it isn't a terminal, and reads its descriptor, at its
      # end at once
      IRB.conf[:PROMPT_MODE] = :DEFAULT
      input = IRB::RelineInputMethod.new(IRB::RegexpCompletor.new)
      # It opened IOs of its own on STDIN's descriptor and STDOUT's, which
      # (STDOUT being a Stream) is the terminal's. Replaced here, they'd
      # close those descriptors whenever they're collected, the terminal's
      # mid-session on a busy machine, ending the REPL with what was typed
      # unread.
      %i[@stdin @stdout].each { |name| input.instance_variable_get(name).autoclose = false }
      input.instance_variable_set(:@stdin, terminal)
      input.instance_variable_set(:@stdout, terminal)
      IRB::Irb.new(IRB::WorkSpace.new(TOPLEVEL_BINDING), input).run(IRB.conf)
    end

    # The attach program's lines: Ctrl-C and resizes from its terminal
    def control(thread)
      Thread.new do
        Thread.current.report_on_exception = false
        while (line = @connection.gets)
          case JSON.parse(line)["type"]
          when "interrupt" then thread.raise(Interrupt) if thread.alive?
          when "winch" then Process.kill("WINCH", Process.pid)
          end
          @server.touch
        end
        thread.raise(Interrupt) if thread.alive?
        thread.kill
      rescue IOError, SystemCallError, JSON::ParserError
        thread.kill
      end
    end
  end

  setup
end

if $PROGRAM_NAME == __FILE__
  base, name = ARGV
  Execute.server = Execute::Server.new(base, name)
  Execute.server.boot
end
