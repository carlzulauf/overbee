module Rbbot
  # What a chat's host is like, asked when the chat starts, for the system
  # prompt: a Ruby script run there like any other, so it's recorded too. It
  # also lists the host's skills (see Rbbot::SkillCatalog), which saves a
  # round trip.
  module Probe
    SCRIPT = SkillCatalog::SCAN + <<~'RUBY'
      require "etc"
      require "json"
      require "open3"
      require "socket"
      require "time"

      def git(*args)
        output, status = Open3.capture2e("git", *args)
        output.rstrip if status.success?
      rescue SystemCallError
        nil
      end

      def os_name
        release = File.read("/etc/os-release")
        release[/^PRETTY_NAME="?([^"\n]*)"?$/, 1]
      rescue SystemCallError
        nil
      end

      uname = Etc.uname
      branch = git("rev-parse", "--abbrev-ref", "HEAD")
      status = git("status", "--short") if branch

      puts JSON.generate(
        hostname: Socket.gethostname,
        os: os_name || uname[:sysname],
        kernel: "#{uname[:sysname]} #{uname[:release]} #{uname[:machine]}",
        ruby: RUBY_DESCRIPTION,
        user: Etc.getpwuid.name,
        home: Dir.home,
        directory: Dir.pwd,
        time: Time.now.iso8601,
        git: branch && {branch: branch, status: status.to_s.lines.first(30).join, changes: status.to_s.lines.size},
        skills: {
          user: list_skills(File.join(Dir.home, ".agents", "skills")),
          project: list_skills(File.join(Dir.pwd, ".agents", "skills"))
        }
      )
    RUBY

    # The environment as a Hash with string keys, or one with "error" when
    # the probe couldn't run, which a chat can go on without
    def self.run(context)
      script = context.run_ruby(SCRIPT, tool: "probe", lint: false, approve: false)
      return {"error" => script.stderr.presence&.strip || script.status, "skills" => {}} unless script.success?
      JSON.parse(script.stdout)
    rescue JSON::ParserError => e
      {"error" => "The probe's output wasn't JSON: #{e.message}", "skills" => {}}
    end

    # The system prompt's section on the environment
    def self.prompt(environment)
      return "The environment couldn't be probed: #{environment["error"]}" if environment["error"]

      lines = [
        "- Host: #{environment["hostname"]}, #{environment["os"]} (#{environment["kernel"]})",
        "- Ruby: #{environment["ruby"]}",
        "- User: #{environment["user"]}, home #{environment["home"]}",
        "- Working directory: #{environment["directory"]}",
        "- Time: #{environment["time"]}"
      ]
      lines << git(environment["git"]) if environment["git"]
      "## Environment\n\n#{lines.join("\n")}"
    end

    def self.git(git)
      return "- Git: on #{git["branch"]}, with no changes" if git["changes"].to_i.zero?
      status = git["status"].to_s.chomp
      more = git["changes"].to_i - status.lines.size
      status += "\n… and #{more} more" if more > 0
      "- Git: on #{git["branch"]}, with #{git["changes"]} changed #{"file".pluralize(git["changes"].to_i)}:\n  ```\n#{status.indent(2)}\n  ```"
    end
  end
end
