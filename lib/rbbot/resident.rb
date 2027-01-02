module Rbbot
  # Resident Ruby processes: one per chat on its host, which runs every
  # execute_ruby script the chat's model writes, so what one script defines
  # is there for the next. A project can have one too, for its REPL. See
  # doc/completed/persistent-ruby.md.
  #
  # The process is resident/server.rb, run on the host in the project's dev
  # shell (Runner::LAUNCH), listening on a Unix socket in a private
  # directory there. overbee reaches it through resident/client.rb, which
  # the host's own ruby (or rbbot-ruby) runs, over SSH for a remote host.
  # The client starts the process when there's none, so overbee sends the
  # server's source and the prelude of rbbot's extensions with every
  # script, and they're used only then.
  #
  #   run = Rbbot::Resident.start(host, directory, "puts 1", name: "chat-29", chat:) { |stream, text| ... }
  #   run.wait   # => Rbbot::Resident::Run::Result
  #   Rbbot::Resident.processes(host)   # => [{"name" => "chat-29", "pid" => ..., ...}]
  #   Rbbot::Resident.shutdown(host, "chat-29")
  module Resident
    SERVER = Pathname(__dir__).join("resident", "server.rb")
    CLIENT = Pathname(__dir__).join("resident", "client.rb")
    # A process with no script and no REPL for this long ends itself, unless
    # a script called Execute.preserve!
    IDLE_TIMEOUT = 1.hour
    # How many of a process's scripts run at once
    MAX_RUNS = 8
    # How long the client of a status or shutdown request has
    REQUEST_TIMEOUT = 15

    # Run as sh -c on the host, with rbbot-ruby's path (empty when there's
    # none) as $1, and ruby's arguments after: rbbot-ruby when it's there,
    # as its version's known, and else the host's ruby. Not the dev shell:
    # the client needs nothing of the project's.
    LAUNCH = <<~SH.squish
      fallback="$1"; shift;
      if [ -n "$fallback" ] && [ -x "$fallback/bin/ruby" ]; then exec "$fallback/bin/ruby" "$@"; fi;
      if command -v ruby >/dev/null; then exec ruby "$@"; fi;
      echo "rbbot: there is no ruby here" >&2; exit 127
    SH

    # This overbee's processes are kept apart from another's on the same
    # host (production's and development's, say), by its database
    def self.instance
      @instance ||= begin
        database = ActiveRecord::Base.connection_db_config.database.to_s
        Digest::SHA256.hexdigest("#{Rails.env}:#{File.expand_path(database, Rails.root)}").first(12)
      end
    end

    # Where this overbee's processes are on this machine, as client.rb works
    # it out
    def self.local_directory
      runtime = ENV["XDG_RUNTIME_DIR"].presence
      root = (runtime && File.directory?(runtime)) ? File.join(runtime, "overbee") : File.join(Dir.tmpdir, "overbee-1000")
      File.join(root, "ruby", instance)
    end

    def self.name_for(chat: nil, project: nil)
      chat ? "chat-#{chat.id}" : "project-#{project.id}"
    end

    # Starts a script in the process, which starts too when there's none.
    # A block gets output as it comes, as (:stdout or :stderr, text).
    def self.start(host, directory, source, name:, chat: nil, project: nil, run: {}, timeout: Runner::TIMEOUT, &on_output)
      header = header("run", host:, directory:, name:, chat:, project:, run: run.merge(timeout:), fallback: RbbotRuby.on(host).to_s)
      Run.new(host, header, payload(source), timeout:, on_output:).tap(&:start)
    end

    # The processes this overbee has on the host, as each reports its
    # status, or nil when the host couldn't be asked
    def self.processes(host)
      frame = request(host, header("status", host:))
      frame["processes"] if frame&.dig("type") == "processes"
    end

    # Ends a process. True once it's gone, whether it ended or was gone
    # already.
    def self.shutdown(host, name)
      frame = request(host, header("shutdown", host:, name:))
      %w[ok gone].include?(frame&.dig("type"))
    end

    # Starts the process if it isn't running, as a REPL attaching wants.
    # Returns the client's frame: {"type" => "ready", "started" => ...}, or
    # {"type" => "error", "message" => ...}. A process about to start gets
    # the gems rbbot's extensions need installed first, Pry among them, as
    # a chat's probe would (a REPL can come before any chat on the host,
    # or after its ruby's updated, which has a gem directory of its own).
    def self.ensure_running(host, directory, name:, chat: nil, project: nil)
      Extensions.install_missing(host, directory) unless processes(host).to_a.any? { it["name"] == name }
      header = header("ensure", host:, directory:, name:, chat:, project:, fallback: RbbotRuby.on(host).to_s)
      request(host, header, payload(""), timeout: 330) ||
        {"type" => "error", "message" => "The client didn't answer."}
    end

    # What a terminal runs to attach a REPL to the process
    def self.attach_command(host, name)
      host.interactive_command(*client_argv(host, header("attach", host:, name:)))
    end

    # The client's header. fallback is rbbot-ruby's path on the host, for
    # starting a process in a project with no ruby of its own; asking about
    # processes needs no ruby but the client's, so it doesn't wait for it.
    def self.header(mode, host:, directory: nil, name: nil, chat: nil, project: nil, run: nil, fallback: RbbotRuby.on(host, wait: false).to_s)
      {mode:, instance:, name:, directory:, run:, fallback:, launch: Runner::LAUNCH,
       config: {gems: Extensions.gems, instance:, chat: chat&.id, project: (project || chat&.project)&.id,
                idle_timeout: IDLE_TIMEOUT.to_i, max_runs: MAX_RUNS}}.compact
    end

    # What the client needs to start the process, should there be none
    def self.payload(source)
      {"source" => source.to_s, "prelude" => Extensions.prelude(resident: true).to_s, "server" => SERVER.read}
    end

    # The argv that runs the client on the host
    def self.client_argv(host, header)
      ["sh", "-c", LAUNCH, "rbbot", RbbotRuby.on(host, wait: false).to_s, "-e", CLIENT.read, JSON.generate(header)]
    end

    def self.command(host, header) = host.command(*client_argv(host, header))

    # A request that's answered with one frame
    def self.request(host, header, payload = {}, timeout: REQUEST_TIMEOUT)
      run = Run.new(host, header, payload, timeout:).tap(&:start)
      run.close_input
      run.wait
      run.frames.last
    end
  end
end
