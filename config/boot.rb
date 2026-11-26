ENV["PORT"] ||= "3335"
ENV["BUNDLE_GEMFILE"] ||= File.expand_path("../Gemfile", __dir__)

require "bundler/setup" # Set up gems listed in the Gemfile.
require "bootsnap/setup" # Speed up boot time by caching expensive operations.

# tzinfo looks for zoneinfo only where distributions keep it, so TZDIR, which
# NixOS sets and overbee's package sets where nothing has, points it there.
# The package's build has no zoneinfo of its own.
if ENV["TZDIR"] && File.directory?(ENV["TZDIR"])
  require "tzinfo"
  TZInfo::DataSource.set(:zoneinfo, ENV["TZDIR"])
end
