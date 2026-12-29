# The fixture's remote host (carl@remote) is never reachable, so an
# example that runs ssh for real waits out its timeout (seconds) and passes
# by accident. Running ssh in a spec fails it instead, naming what to stub:
# Host#run, or what asked for it, such as Host#home.
require "open3"

module NoRealSsh
  class Error < StandardError; end

  %i[popen2 popen2e popen3 capture2 capture2e capture3].each do |method|
    define_method(method) do |*args, **options, &block|
      NoRealSsh.check!(args)
      super(*args, **options, &block)
    end
  end

  def self.check!(args)
    argv = args.reject { it.is_a?(Hash) }.flatten
    return unless argv.first == "ssh"
    raise Error, "a spec ran #{argv.join(" ").truncate(80)}: stub Host#run, or what called it"
  end
end

Open3.singleton_class.prepend(NoRealSsh)
