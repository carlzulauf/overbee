require "rubygems/package"

module Rbbot
  # The skills a chat can activate, in the Agent Skills format (see
  # doc/completed/rbbot.md), from six scopes, each overriding the ones before it by
  # name. The first three are the server's, scanned here each time a
  # catalog's made: rbbot's own in lib/rbbot/skills/, then ~/.agents/skills/
  # and ~/.config/overbee/skills/ (under XDG_CONFIG_HOME). The last three are
  # the project's, in the chat's directory on its host: .agents/skills/,
  # .overbee/skills/ and .rbbot/skills/, listed by the environment probe
  # (Rbbot::Probe), which runs SCAN there.
  #
  # A server's skill used on another host has its files copied there when
  # it's activated, to ~/.cache/overbee/skills/<name>-<digest>, so the paths
  # it gives the model are paths the model's scripts can reach.
  #
  # Parsing is lenient: a skill with no description, or frontmatter that
  # isn't YAML, is skipped, and a name that doesn't match its directory is
  # used anyway. Either way there's a diagnostic, for the GUI.
  class SkillCatalog
    Skill = Data.define(:name, :description, :dir, :scope) do
      # Whether it's the server's, rather than the chat's project's
      def server? = SERVER_SCOPES.include?(scope)
    end

    BUILT_IN = Rails.root.join("lib/rbbot/skills")
    SERVER_SCOPES = %w[built_in user user_overbee]
    # The project's scopes, by their directories in the project
    PROJECT_DIRECTORIES = {"project" => ".agents/skills", "project_overbee" => ".overbee/skills", "project_rbbot" => ".rbbot/skills"}
    SCOPES = SERVER_SCOPES + PROJECT_DIRECTORIES.keys
    # Where a server's skill's files are copied to on another host
    HOST_CACHE = "~/.cache/overbee/skills"

    # The server's scopes, by their directories
    def self.default_server_directories
      config = ENV["XDG_CONFIG_HOME"].presence || File.join(Dir.home, ".config")
      {"built_in" => BUILT_IN, "user" => Pathname(Dir.home).join(".agents/skills"), "user_overbee" => Pathname(config).join("overbee/skills")}
    end
    # Which tests point elsewhere
    mattr_accessor :server_directories, default: default_server_directories

    NAME = /\A[a-z0-9]+(?:-[a-z0-9]+)*\z/
    FRONTMATTER = /\A---[ \t]*\r?\n(.*?)\r?\n---[ \t]*(?:\r?\n|\z)/m

    # Ruby that lists the skills under a directory: each subdirectory with a
    # SKILL.md, and that file's frontmatter. Only the scope's directory and
    # its children are looked at, so a skill's link to itself, as the ones in
    # ~/.agents/skills have, isn't followed round.
    SCAN = <<~'RUBY'
      def list_skills(root)
        return [] unless File.directory?(root)

        Dir.children(root).sort.filter_map do |entry|
          dir = File.join(root, entry)
          skill_file = File.join(dir, "SKILL.md")
          next unless File.directory?(dir) && File.file?(skill_file)

          text = File.read(skill_file, 64 * 1024).to_s.scrub
          { "dir" => dir, "frontmatter" => text[/\A---[ \t]*\r?\n(.*?)\r?\n---[ \t]*(?:\r?\n|\z)/m, 1] }
        rescue SystemCallError => e
          { "dir" => dir, "error" => e.message }
        end
      end
    RUBY

    # A skill's files, other than SKILL.md. Find doesn't follow links to
    # directories, so a link to the skill's own directory isn't a loop.
    FILES = <<~'RUBY'
      require "find"

      def skill_files(dir, limit = 200)
        files = []
        Find.find(dir) do |path|
          Find.prune if files.size >= limit
          files << path.delete_prefix("#{dir}/") if File.file?(path)
        end
        files.sort - ["SKILL.md"]
      end
    RUBY

    # The same code, here, for the built-in skills
    class_eval(SCAN + FILES)
    private :list_skills, :skill_files

    # Ruby that reads an activated skill on the host
    READ = FILES + <<~RUBY
      dir = RBBOT_DATA.fetch("dir")
      rbbot_result(text: File.read(File.join(dir, "SKILL.md")).scrub, files: skill_files(dir))
    RUBY

    def self.strip_frontmatter(text) = text.sub(FRONTMATTER, "")

    attr_reader :diagnostics

    # listings is the probe's "skills", the project's scopes:
    # {"project" => [...], "project_overbee" => [...], ...}. Any other scope
    # in it, as an older probe's "user", is ignored. server is the server's
    # scopes' directories, scanned here, which the settings page leaves out
    # for each chat's listings. The disabled names, turned off on the
    # settings page (see ContextToggle), are left out, from every scope.
    def initialize(listings = {}, server: self.class.server_directories, disabled: [])
      @diagnostics = []
      @skills = {}
      scopes = server.to_h.slice(*SERVER_SCOPES).transform_values { list_skills(it.to_s) }
      scopes.merge!(listings.to_h.slice(*PROJECT_DIRECTORIES.keys))
      SCOPES.each { |scope| Array(scopes[scope]).each { |listing| add(parse(listing, scope)) } }
      @skills.except!(*disabled)
    end

    def skills = @skills.values
    def [](name) = @skills[name.to_s]
    def names = @skills.keys
    def empty? = @skills.empty?

    # The skill's instructions for the model, as activate_skill returns them:
    # its body, its directory, and a list of its other files. A server's
    # skill on another host gives the directory its files are copied to
    # there, or none when it has no other files.
    def activate(name, context)
      skill = self[name] or return
      text, files = skill.server? ? read_here(skill) : read_on_host(skill, context)
      return text if files.nil?
      dir = skill.dir
      if skill.server? && !context.host.local?
        dir = files.any? ? copy_to_host(skill, files, context) : nil
        return dir if dir&.start_with?("Error:")
      end
      body = self.class.strip_frontmatter(text).strip
      return %(<skill_content name="#{skill.name}">\n#{body}\n</skill_content>\n) if dir.nil?
      listing = files.any? ? files.map { |file| "- #{file}" }.join("\n") : "(none)"
      <<~TEXT
        <skill_content name="#{skill.name}">
        #{body}

        Skill directory: #{dir}
        Paths in this skill are relative to it. Its other files:
        #{listing}
        </skill_content>
      TEXT
    end

    private

    def read_here(skill)
      [File.read(File.join(skill.dir, "SKILL.md")), skill_files(skill.dir)]
    end

    # Copies the skill's directory to the host, as a tar, under HOST_CACHE,
    # named by a digest of its files, so a copy that's there already is used,
    # and a changed skill gets a new one. Returns the copy's absolute path,
    # or an error.
    def copy_to_host(skill, files, context)
      tar, digest = pack(skill.dir, ["SKILL.md", *files])
      target = "#{HOST_CACHE}/#{File.basename(skill.dir)}-#{digest[0, 12]}"
      result = Transfer.new(context.host, context.directory).unpack(target, from: StringIO.new(tar), size: tar.bytesize)
      return result.output.strip if result.success?
      "Error: the #{skill.name} skill's files couldn't be copied to the host: #{result.stderr.presence || result.status}"
    end

    # A tar of the files, and a digest of their names, modes and contents
    # (a tar's own bytes hold the time it was made)
    def pack(dir, files)
      digest = Digest::SHA256.new
      tar = StringIO.new(+"".b)
      Gem::Package::TarWriter.new(tar) do |writer|
        files.each do |file|
          path = File.join(dir, file)
          content = File.binread(path)
          mode = File.stat(path).mode & 0o755
          digest << "#{file}\0#{mode}\0#{content.bytesize}\0" << content
          writer.add_file(file, mode) { it.write(content) }
        end
      end
      [tar.string, digest.hexdigest]
    end

    # The SKILL.md and file list, or an error and nil
    def read_on_host(skill, context)
      reading = HostCall.new(READ, dir: skill.dir)
      script = context.run_ruby(reading.source, tool: "activate_skill", lint: false, approve: false)
      return ["Error: #{script.stderr.presence&.strip || script.status}", nil] unless script.success?
      reading.result(script.stdout).values_at("text", "files")
    rescue HostCall::Error => e
      ["Error: #{e.message}", nil]
    end

    def add(skill)
      return unless skill
      if (shadowed = @skills[skill.name])
        Rails.logger.info "[rbbot] skill #{skill.name} in #{skill.dir} shadows the one in #{shadowed.dir}"
      end
      @skills[skill.name] = skill
    end

    def parse(listing, scope)
      dir = listing["dir"].to_s
      return problem(dir, "couldn't be read: #{listing["error"]}") if listing["error"]
      return problem(dir, "has no frontmatter") if listing["frontmatter"].nil?

      data = YAML.safe_load(listing["frontmatter"], permitted_classes: [Date, Time])
      return problem(dir, "has frontmatter that isn't a mapping") unless data.is_a?(Hash)
      description = data["description"].to_s.strip
      return problem(dir, "has no description") if description.empty?

      directory_name = File.basename(dir)
      name = data["name"].to_s.strip.presence || directory_name
      @diagnostics << "#{dir}: its name, #{name}, doesn't match its directory" if name != directory_name
      @diagnostics << "#{dir}: #{name} isn't a valid skill name" unless name.match?(NAME)
      Skill.new(name:, description:, dir:, scope:)
    rescue Psych::Exception => e
      problem(dir, "has frontmatter that isn't YAML: #{e.message}")
    end

    def problem(dir, message)
      @diagnostics << "#{dir}: #{message}, so it was skipped"
      nil
    end
  end
end
