require_relative "boot"

require "rails"
# Pick the frameworks you want:
require "active_model/railtie"
# require "active_job/railtie"
require "active_record/railtie"
# require "active_storage/engine"
require "action_controller/railtie"
# require "action_mailer/railtie"
# require "action_mailbox/engine"
# require "action_text/engine"
require "action_view/railtie"
# require "action_cable/engine"
# require "rails/test_unit/railtie"

# Require the gems listed in Gemfile, including any gems
# you've limited to :test, :development, or :production.
Bundler.require(*Rails.groups)

module Overbee
  # The origin a request arrived on, if it's one of ours, or else the first
  # configured one, so a forged Host header can't choose a callback URL.
  def self.origin_for(request)
    origin = request.base_url
    ours?(origin) ? origin : OVERBEE[:urls].first
  end

  def self.ours?(origin)
    OVERBEE[:urls].include?(origin) || (OVERBEE[:machine_names] && OVERBEE[:urls].include?(on_localhost(origin)))
  end

  # The url with a machine's dotless name, like frix or nax, swapped for
  # localhost, or nil for any other host
  def self.on_localhost(url)
    uri = URI(url)
    return unless uri.host.to_s.match?(/\A[^.]+\z/)
    uri.host = "localhost"
    uri.to_s
  end

  class Application < Rails::Application
    # Initialize configuration defaults for originally generated Rails version.
    config.load_defaults 8.1

    # Please, add to the `ignore` list any other `lib` subdirectories that do
    # not contain `.rb` files, or that should not be reloaded or eager loaded.
    # Common ones are `templates`, `generators`, or `middleware`, for example.
    config.autoload_lib(ignore: %w[assets tasks])

    # Configuration for the application, engines, and railties goes here.
    #
    # These settings can be overridden in specific environments using the files
    # in config/environments, which are processed later.
    #
    # config.time_zone = "Central Time (US & Canada)"
    # config.eager_load_paths << Rails.root.join("extras")

    # Each terminal emulator is one self-contained directory. See emulators/.
    config.assets.paths << Rails.root.join("emulators")

    # Don't generate system test files.
    config.generators.system_tests = nil
  end
end
