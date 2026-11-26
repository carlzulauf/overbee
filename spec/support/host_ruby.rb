require "open3"

# The ruby rbbot's scripts run on: the host's own, on Host.child_path, which
# leaves out the dev shell's, so it can be a version other than the specs'
module HostRuby
  def self.version = probe("RUBY_VERSION")
  def self.description = probe("RUBY_DESCRIPTION")

  def self.probe(constant)
    @probes ||= {}
    @probes[constant] ||= Open3.capture2(Host.child_env, "ruby", "-e", "print #{constant}", unsetenv_others: true).first
  end
end
