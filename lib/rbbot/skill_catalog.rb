module Rbbot
  # The skills a chat can activate, in the Agent Skills format (see
  # doc/rbbot.md), from three scopes, each overriding the ones before it by
  # name: rbbot's own in lib/rbbot/skills/, then ~/.agents/skills/ and
  # <project>/.agents/skills/ on the chat's host. The host's are listed by the
  # environment probe (Rbbot::Probe), which runs SCAN there; the built-in ones
  # are scanned here, the same way.
  #
  # Parsing is lenient: a skill with no description, or frontmatter that
  # isn't YAML, is skipped, and a name that doesn't match its directory is
  # used anyway. Either way there's a diagnostic, for the GUI.
  class SkillCatalog
    Skill = Data.define(:name, :description, :dir, :scope) do
      def built_in? = scope == "built_in"
    end

    BUILT_IN = Rails.root.join("lib/rbbot/skills")
    SCOPES = %w[built_in user project]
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
      require "json"

      dir = JSON.parse(DATA.read).fetch("dir")
      puts JSON.generate(text: File.read(File.join(dir, "SKILL.md")).scrub, files: skill_files(dir))
    RUBY

    def self.strip_frontmatter(text) = text.sub(FRONTMATTER, "")

    attr_reader :diagnostics

    # The skills under a directory on this machine, listed as the probe lists
    # a host's, for the settings page
    def self.list(root) = allocate.send(:list_skills, root.to_s)

    # listings is the probe's "skills": {"user" => [...], "project" => [...]}.
    # The disabled names, turned off on the settings page (see
    # ContextToggle), are left out, from every scope.
    def initialize(listings = {}, built_in: BUILT_IN, disabled: [])
      @diagnostics = []
      @skills = {}
      scopes = {"built_in" => list_skills(built_in.to_s)}.merge(listings.to_h.slice("user", "project"))
      SCOPES.each { |scope| Array(scopes[scope]).each { |listing| add(parse(listing, scope)) } }
      @skills.except!(*disabled)
    end

    def skills = @skills.values
    def [](name) = @skills[name.to_s]
    def names = @skills.keys
    def empty? = @skills.empty?

    # The skill's instructions for the model, as activate_skill returns them:
    # its body, its directory, and a list of its other files
    def activate(name, context)
      skill = self[name] or return
      text, files = skill.built_in? ? read_built_in(skill) : read_on_host(skill, context)
      return text if files.nil?
      listing = files.any? ? files.map { |file| "- #{file}" }.join("\n") : "(none)"
      <<~TEXT
        <skill_content name="#{skill.name}">
        #{self.class.strip_frontmatter(text).strip}

        Skill directory: #{skill.dir}
        Paths in this skill are relative to it. Its other files:
        #{listing}
        </skill_content>
      TEXT
    end

    private

    def read_built_in(skill)
      [File.read(File.join(skill.dir, "SKILL.md")), skill_files(skill.dir)]
    end

    # The SKILL.md and file list, or an error and nil
    def read_on_host(skill, context)
      script = context.run_ruby(Rbbot.with_data(READ, dir: skill.dir), tool: "activate_skill", lint: false, approve: false)
      return ["Error: #{script.stderr.presence&.strip || script.status}", nil] unless script.success?
      JSON.parse(script.stdout).values_at("text", "files")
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
