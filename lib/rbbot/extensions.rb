module Rbbot
  # Ruby loaded before every script a model runs with execute_ruby, so
  # scripts can use what it adds without requiring anything: a gem, helper
  # methods, classes. Each extension is a file in lib/rbbot/ext/, found by
  # listing the directory, and is run on the chat's host, by the host's ruby,
  # not in overbee. See doc/completed/rbbot_extending.md.
  #
  # Comments at the top of the file tell overbee what the extension needs and
  # what to tell the model:
  #
  #   # rbbot-gem: faraday ~> 2.15
  #   # rbbot-doc: `Faraday` is loaded on first use, for HTTP requests, such
  #   #   as `Faraday.get(url).body`.
  #   autoload :Faraday, "faraday"
  #
  # A `rbbot-doc:` line, and the comment lines indented under it, is one line
  # of execute_ruby's description. A `rbbot-gem:` line is a gem, with
  # optional version requirements split by commas, which the environment
  # probe installs on the host when it's missing there (into GEM_DIR: the
  # project's gems in its dev shell, and otherwise a directory apart from
  # the host's own), and which is activated before the extension runs.
  #
  # The extensions go to the host as one file, PRELUDE, which ruby requires
  # before the script (see Rbbot::Runner), so the script's own line numbers
  # don't change. An extension that raises LoadError, as when its gem isn't
  # there, is skipped with a warning on stderr, and one that doesn't parse is
  # left out with a warning in the log, so neither stops scripts running.
  module Extensions
    Extension = Data.define(:name, :path, :source, :docs, :gems)

    mattr_accessor :directory, default: Pathname(__dir__).join("ext")

    DIRECTIVE = /\A#\s*rbbot-(doc|gem):\s*(.*?)\s*\z/
    CONTINUATION = /\A#\s{2,}(\S.*?)\s*\z/

    # Ruby, run on the host, that puts the directory rbbot's gems go in ahead
    # of the host's gem paths, in this process only. In a project's dev
    # shell (see Rbbot::Runner), that's the project's own: the GEM_HOME the
    # dev shell set, or the user's gem directory when it's the store's,
    # which isn't writable. Otherwise it's rbbot's own, one per Ruby version,
    # kept apart from the host's gems, so programs the script starts see
    # those as they were. The full version, not the ABI's (4.0.0): a nix
    # ruby's native gems link its exact libruby, so 4.0.9 can't load 4.0.10's.
    GEM_DIR = <<~'RUBY'
      rbbot_gems = if ENV["IN_NIX_SHELL"]
        File.writable?(Gem.dir) ? Gem.dir : Gem.user_dir
      else
        File.join(Dir.home, ".cache", "overbee", "rbbot", "gems", "#{RUBY_ENGINE}-#{RUBY_VERSION}")
      end
      Gem.paths = {"GEM_HOME" => Gem.dir, "GEM_PATH" => [rbbot_gems, *Gem.path].uniq.join(File::PATH_SEPARATOR)}
    RUBY

    # Ruby that installs gems, as [name, requirements] pairs, into rbbot's
    # gem directory, giving the gems it installed as its result (it runs as
    # a HostCall), and failing if any couldn't be. That directory is made
    # GEM_HOME, rather than passed as install_dir, which would ignore the
    # host's own gems and install fresh copies of its default gems too,
    # building the native ones.
    INSTALLER = <<~RUBY
      require "rubygems/dependency_installer"

      def install_gems(gems, into:)
        Gem::DefaultUserInteraction.ui = Gem::SilentUI.new
        Gem.paths = {"GEM_HOME" => into, "GEM_PATH" => Gem.path.join(File::PATH_SEPARATOR)}
        installed = []
        failed = {}
        gems.each do |name, requirements|
          installer = Gem::DependencyInstaller.new(document: [])
          installer.install(name, Gem::Requirement.new(*requirements))
          installed.concat(installer.installed_gems.map(&:full_name))
        rescue => e
          failed[name] = e.message
        end
        rbbot_result(installed: installed, failed: failed)
        exit(failed.empty?)
      end
    RUBY

    # Ruby that lists which of the gems, as [name, requirements] pairs, the
    # host doesn't have, for the probe
    MISSING = GEM_DIR + <<~RUBY
      def missing_gems(gems)
        gems.reject { |name, requirements| Gem::Specification.find_all_by_name(name, *requirements).any? }
      end
    RUBY

    # Ruby that installs gems on the host: the data is the "gems"
    INSTALL = GEM_DIR + INSTALLER + <<~RUBY
      install_gems(RBBOT_DATA.fetch("gems"), into: rbbot_gems)
    RUBY

    # Ruby that installs those of the "gems" the host hasn't got
    INSTALL_MISSING = MISSING + INSTALLER + <<~RUBY
      install_gems(missing_gems(RBBOT_DATA.fetch("gems")), into: rbbot_gems)
    RUBY

    # Every extension, on or off
    def self.all
      directory.glob("*.rb").sort.filter_map { |path| parse(path) }
    end

    # The extensions not turned off on the settings page (see ContextToggle),
    # which are the ones the model's scripts get
    def self.enabled
      disabled = ContextToggle.disabled(:extension)
      all.reject { |extension| disabled.include?(extension.name) }
    end

    # Lines for execute_ruby's description
    def self.docs(extensions = enabled) = extensions.flat_map(&:docs)

    # [name, requirements] for each gem, as the probe and installer take them
    def self.gems(extensions = enabled) = extensions.flat_map(&:gems).uniq

    # The file ruby requires before a model's script, or nil when there are
    # no extensions. A resident process (see Rbbot::Resident) activates the
    # gems itself, as the project's bundle may have them, so its prelude
    # leaves that out.
    def self.prelude(extensions = enabled, resident: false)
      return if extensions.empty?
      header = "# rbbot's extensions, from overbee's lib/rbbot/ext/, loaded before the script\n\n"
      header += GEM_DIR unless resident
      [header, *extensions.map { |extension| section(extension, activate: !resident) }].join("\n")
    end

    # Installs missing gems on the context's host, returning what the probe
    # keeps: {"installed" => [...]}, or with "error" when it couldn't
    def self.install(context, gems)
      installing = HostCall.new(INSTALL, gems:)
      script = context.run_ruby(installing.source, tool: "install_gems", lint: false, approve: false)
      result = installing.result(script.stdout)
      return {"installed" => result["installed"].to_a} if script.success?
      failed = result["failed"].to_h.map { |name, message| "#{name}: #{message}" }
      {"installed" => result["installed"].to_a, "error" => failed.join("; ").presence || script.stderr.presence&.strip || script.status}
    rescue HostCall::Error => e
      {"installed" => [], "error" => script.stderr.presence&.strip || e.message}
    end

    # Installs the gems the host hasn't got, as the probe does for a chat,
    # for a process that starts without one: a REPL's, whose Pry is one of
    # them. Not recorded as a Script, as there's no chat to show it in. The
    # Runner's result, or nil when there are no gems; a failure's logged,
    # as the process starts without them, saying so in its log.
    def self.install_missing(host, directory, gems = self.gems)
      return if gems.empty?
      installing = HostCall.new(INSTALL_MISSING, gems:)
      result = Runner.new(host, directory).run(installing.source)
      unless result.status == :ran && result.exit_status.zero?
        Rails.logger.warn "[rbbot] couldn't install rbbot's gems on #{host.name}: #{(installing.output(result.stdout) || result.stderr).to_s.strip}"
      end
      result
    end

    def self.parse(path)
      source = path.read
      docs, gems = directives(source)
      extension = Extension.new(name: path.basename(".rb").to_s, path:, source:, docs:, gems:)
      return extension if Prism.parse(section(extension)).success?
      Rails.logger.warn "[rbbot] the extension in #{path} doesn't parse, so it was left out"
      nil
    end

    # The rbbot-doc and rbbot-gem comments in the file's leading comments
    def self.directives(source)
      docs = []
      gems = []
      current = nil
      source.each_line(chomp: true) do |line|
        break unless line.start_with?("#") || line.blank?
        if (match = DIRECTIVE.match(line))
          current = match[1]
          (current == "doc") ? docs << match[2] : gems << gem(match[2])
        elsif current == "doc" && (match = CONTINUATION.match(line))
          docs.last << " " << match[1]
        else
          current = nil
        end
      end
      [docs.compact_blank, gems.compact]
    end

    def self.gem(text)
      name, requirements = text.split(/\s+/, 2)
      [name, requirements.to_s.split(",").map(&:strip).compact_blank] if name.present?
    end

    # An extension as it goes in the prelude: its gems activated, and then
    # its source, with a LoadError from either a warning
    def self.section(extension, activate: true)
      activations = activate ? extension.gems.map { |name, requirements| "gem #{[name, *requirements].map(&:inspect).join(", ")}\n" } : []
      <<~RUBY
        # #{extension.name}.rb
        begin
        #{activations.join}#{extension.source.chomp}
        rescue LoadError => e
          warn #{"rbbot: the #{extension.name} extension wasn't loaded: ".inspect} + e.message
        end
      RUBY
    end

    private_class_method :parse, :directives, :gem, :section
  end
end
