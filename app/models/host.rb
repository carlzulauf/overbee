require "etc"
require "open3"
require "shellwords"
require "tempfile"

# A machine with tmux on it: the one overbee runs on, or one reached over SSH.
# Everything that runs a command goes through here, always as an argv array.
# A new database starts with this machine (Host.ensure_this_machine!), and the
# rest are added, disabled and deleted on the dashboard. Overbee never asks a
# disabled one for anything.
class Host < ApplicationRecord
  Result = Struct.new(:output, :success) do
    alias_method :success?, :success
  end

  SSH_OPTIONS = %w[
    -o BatchMode=yes -o ConnectTimeout=3 -o ServerAliveInterval=15
    -o ControlMaster=auto -o ControlPath=~/.ssh/overbee-%C -o ControlPersist=60s
  ]
  OFFLINE_BACKOFF = 30.seconds
  PROJECTS_TTL = 60.seconds
  # Left alone so a shell behaves as it would over SSH, and so nothing of the
  # app's own ruby, gems or secrets leaks into what runs in the terminal
  INHERITED_ENV = %w[HOME USER LOGNAME LANG LC_ALL LC_CTYPE XDG_RUNTIME_DIR DBUS_SESSION_BUS_ADDRESS TMUX_TMPDIR SSH_AUTH_SOCK LOCALE_ARCHIVE TZDIR]

  # Safe in a URL and a DOM id. An SSH target can't start with "-", which ssh
  # would take as an option.
  NAME = /\A[A-Za-z0-9][A-Za-z0-9_.-]*\z/
  SSH = /\A(?:[A-Za-z0-9_][A-Za-z0-9_.-]*@)?[A-Za-z0-9_][A-Za-z0-9_.-]*\z/

  # The projects overbee has touched here. tproj's and tmux's come from
  # HostProjects, with these.
  has_many :projects, dependent: :destroy

  normalizes :name, with: ->(name) { name.strip }
  normalizes :ssh, with: ->(ssh) { ssh.strip.presence }

  validates :name, presence: true, uniqueness: {case_sensitive: false}, length: {maximum: 63},
    format: {with: NAME, message: "uses letters, numbers, ., - and _"}
  validates :ssh, length: {maximum: 255}, format: {with: SSH, message: "is a host or user@host", allow_nil: true}

  scope :ordered, -> { order(:position, :id) }
  scope :enabled, -> { where(enabled: true).ordered }
  scope :disabled, -> { where(enabled: false).ordered }

  before_create :place_last
  after_destroy :forget

  # The machine the rbbot CLI runs on, by its hostname: the host of that
  # name, ignoring case and any domain, or whose SSH target is it, or this
  # one when it's overbee's own hostname
  def self.for_cli(hostname, own: Socket.gethostname)
    short = ->(name) { name.to_s.strip.downcase.split(".").first.to_s }
    wanted = short.call(hostname)
    return if wanted.empty?
    hosts = enabled.to_a
    hosts.find { short.call(it.name) == wanted } ||
      hosts.find { it.ssh && short.call(it.ssh.split("@").last) == wanted } ||
      (hosts.find(&:local?) if short.call(own) == wanted)
  end

  # With no hosts at all, as in a new database, there's this machine: the one
  # with no SSH target, by its hostname. It's for the dashboard and the CLI,
  # what's first asked for hosts, so it only comes back when every host is
  # deleted, and isn't asked again once a process has found one.
  def self.ensure_this_machine!(hostname: Socket.gethostname)
    return if @this_machine_ensured
    unless exists?
      name = hostname.to_s.split(".").first.to_s
      create!(name: name.match?(NAME) ? name : "local")
    end
    @this_machine_ensured = true
  rescue ActiveRecord::RecordNotUnique
    @this_machine_ensured = true
  end

  def self.forget_this_machine_ensured
    @this_machine_ensured = nil
  end

  # Swaps places on the dashboard with the enabled machine before it (-1) or
  # after it (1). The disabled ones keep their places among the rest, so one
  # enabled again comes back where it was.
  def move!(direction)
    neighbors = self.class.enabled.to_a
    index = neighbors.index(self) or return
    other_index = index + direction.to_i.clamp(-1, 1)
    return if other_index.negative? || other_index >= neighbors.size || other_index == index
    other = neighbors[other_index]
    hosts = self.class.ordered.to_a
    mine, theirs = hosts.index(self), hosts.index(other)
    hosts[mine], hosts[theirs] = hosts[theirs], hosts[mine]
    transaction do
      hosts.each_with_index { |host, position| host.update_column(:position, position) }
    end
  end

  def to_param
    name
  end

  def local?
    ssh.nil?
  end

  # Where it's reached, for people
  def address
    ssh || "this machine"
  end

  def tmux
    @tmux ||= Tmux.new(self)
  end

  # Offline hosts are skipped for a while, so one down machine doesn't stall
  # every refresh of the dashboard
  def offline?
    self.class.offline_until[name]&.future?
  end

  def mark_offline!
    self.class.offline_until[name] = OFFLINE_BACKOFF.from_now
  end

  def mark_online!
    self.class.offline_until.delete(name)
  end

  def self.offline_until
    @offline_until ||= Concurrent::Map.new
  end

  # The configured tproj projects here. A host with an older tproj, or none,
  # simply has no projects. Config rarely changes, and the dashboard refreshes
  # often, so it's asked at most once a minute. Each request loads its own
  # Host, so the answer is kept by name.
  def tproj_projects
    projects, at = self.class.tproj_cache[name]
    return projects if at&.after?(PROJECTS_TTL.ago)
    # The pair is only stored once there's something for another request to find
    read_tproj_projects.tap { |read| self.class.tproj_cache[name] = [read, Time.current] }
  end

  def self.tproj_cache
    @tproj_cache ||= Concurrent::Map.new
  end

  # A tproj project by the name it's launched with
  def tproj_project(name)
    tproj_projects.detect { |project| project.launch_name == name }
  end

  # Runs a command to completion, returning its stdout. stderr is discarded
  # rather than read: a backgrounded ssh ControlMaster would hold it open.
  def run(*argv, timeout: 5)
    argv = command(*argv)
    Open3.popen2(self.class.child_env, *argv, unsetenv_others: true, err: File::NULL) do |stdin, stdout, wait|
      stdin.close
      output = +""
      reader = Thread.new { output << stdout.read.to_s }
      if wait.join(timeout)
        reader.join(1)
        Result.new(output, wait.value.success?)
      else
        Process.kill("KILL", wait.pid)
        wait.join
        reader.kill
        Result.new("", false)
      end
    end
  rescue SystemCallError => e
    Rails.logger.warn "[overbee] couldn't run #{argv.first}: #{e.message}"
    Result.new("", false)
  end

  # Where a typed directory is, as an absolute path: ~ and relative paths are
  # under the home directory here, as they would be in a shell just logged in.
  # Left as typed when the home directory can't be found.
  def expand_path(directory)
    directory = directory.to_s.strip.presence or return
    return directory if directory.start_with?("/")
    relative = directory.sub(%r{\A~(?:/+|\z)}, "")
    return directory unless home
    relative.empty? ? home : File.join(home, relative)
  end

  # The home directory on this host, asked of the remote one over SSH, and
  # kept a day, so pages showing its paths don't ask on every request. An
  # offline host isn't asked, and one that doesn't answer is marked offline,
  # so a page listing many of its paths, such as a search's results, waits
  # for its timeout once at most, rather than once for each.
  def home
    return @home if defined?(@home)
    @home = if local?
      Dir.home
    elsif offline?
      Rails.cache.read([self, "home"])
    else
      Rails.cache.fetch([self, "home"], expires_in: 1.day, skip_nil: true) do
        result = run("printenv", "HOME")
        mark_offline! unless result.success?
        result.output.strip.presence if result.success?
      end
    end
  end

  # A path on this host, for people: under its home directory, it starts
  # with ~, as /home/carl/projects is ~/projects
  def display_path(path)
    ChatTransfer.home_relative(path.to_s, home)
  end

  # What a PTY runs: the command, here or over ssh -tt
  def interactive_command(*argv) = interactive(*argv)

  # What a PTY runs to attach to a session
  def attach_command(session)
    interactive("tmux", "-u", "attach", "-t", "=#{session}")
  end

  def launch_command(project)
    interactive(*scoped(*tproj, project))
  end

  # tproj: the copy rbbot-ruby carries (vendor/tproj), once it's on this
  # host, or else the host's own
  def tproj
    ruby = RbbotRuby.on(self, wait: false)
    ruby ? ["#{ruby}/bin/tproj"] : ["tproj"]
  end

  # A new tmux server must outlive overbee, which matters only on this
  # machine. Without systemd-run there, it starts unscoped.
  def scoped(*argv)
    return argv unless local? && OVERBEE[:systemd_scope] && self.class.systemd_run?
    ["systemd-run", "--user", "--scope", "--quiet", *argv]
  end

  def self.systemd_run?
    return @systemd_run if defined?(@systemd_run)
    @systemd_run = child_path.split(":").any? { |dir| File.executable?(File.join(dir, "systemd-run")) }
  end

  # Copies a store path here with `nix copy`, the host fetching what it can
  # from its binary caches, so it needs nothing but nix, trusting its user
  # to add to the store. The error, or nil once it's there.
  def copy_store_path(path, what:, timeout:, argv: copy_store_path_command(path))
    Tempfile.create("overbee-copy") do |log|
      env = self.class.child_env.merge("NIX_SSHOPTS" => SSH_OPTIONS.join(" "))
      pid = Process.spawn(env, *argv, unsetenv_others: true, pgroup: true, in: File::NULL, out: log.path, err: [:child, :out])
      copy = Process.detach(pid)
      if !copy.join(timeout)
        begin
          Process.kill("KILL", -pid)
        rescue
          nil
        end
        "copying #{what} to #{name} took too long"
      elsif !copy.value.success?
        "couldn't copy #{what} to #{name}: #{File.read(log.path).lines.last.to_s.strip}"
      end
    end
  end

  def copy_store_path_command(path)
    ["nix", "copy", "--no-check-sigs", "--substitute-on-destination", "--to", "ssh-ng://#{ssh}", path]
  end

  # The argv that runs a command on this host: as it is here, or over SSH
  def command(*argv)
    local? ? argv : ["ssh", *SSH_OPTIONS, ssh, "--", Shellwords.join(argv)]
  end

  # The environment for everything overbee starts
  def self.child_env
    ENV.to_h.slice(*INHERITED_ENV).merge(
      "PATH" => child_path,
      "SHELL" => Etc.getpwuid.shell,
      "TERM" => "xterm-256color",
      "COLORTERM" => "truecolor"
    ).tap { |env| env["LANG"] ||= "C.UTF-8" }
  end

  # The system's PATH, without the app's own ruby, gems and dev shell, and
  # then the package's tools (OVERBEE_TOOLS: tmux, git and diff), for a
  # machine that hasn't its own
  def self.child_path
    home = Dir.home
    usual = ["#{home}/.local/bin", "/run/wrappers/bin", "/etc/profiles/per-user/#{Etc.getpwuid.name}/bin", "#{home}/.nix-profile/bin", "/run/current-system/sw/bin", "/usr/local/bin", "/usr/bin", "/bin"]
    inherited = ENV.fetch("PATH", "").split(":").reject do |path|
      path.start_with?("/nix/store/", "#{home}/.local/share/gems/", Rails.root.to_s) || path.empty?
    end
    tools = ENV["OVERBEE_TOOLS"].to_s.split(":").reject(&:empty?)
    (usual.select { |path| Dir.exist?(path) } + inherited + tools).uniq.join(":")
  end

  private

  def place_last
    self.position = (self.class.maximum(:position) || -1) + 1
  end

  def forget
    self.class.offline_until.delete(name)
    self.class.tproj_cache.delete(name)
  end

  def read_tproj_projects
    result = run(*tproj, "--list", "--json", timeout: 5)
    unless result.success?
      Rails.logger.warn "[overbee] tproj --list failed on #{name}"
      return []
    end
    JSON.parse(result.output).map { |attributes| TprojProject.new(attributes) }
  rescue JSON::ParserError
    Rails.logger.warn "[overbee] tproj --list on #{name} gave invalid JSON"
    []
  end

  def interactive(*argv)
    local? ? argv : ["ssh", "-tt", *SSH_OPTIONS, ssh, "--", Shellwords.join(argv)]
  end
end
