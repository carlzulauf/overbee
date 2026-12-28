require_relative "boot"

require "rails"
# Pick the frameworks you want:
require "active_model/railtie"
require "active_job/railtie"
require "active_record/railtie"
require "active_storage/engine"
require "action_controller/railtie"
# require "action_mailer/railtie"
# require "action_mailbox/engine"
# require "action_text/engine"
require "action_view/railtie"
require "action_cable/engine"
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

  # Whether a request comes from a page of the host it was sent to. Host is the
  # raw header, as seen on both of overbee's URLs, so no configuration is needed.
  def self.same_origin?(request)
    origin = URI(request.origin.to_s)
    expected = (origin.port == origin.default_port) ? origin.host : "#{origin.host}:#{origin.port}"
    origin.host.present? && expected == request.get_header("HTTP_HOST")
  rescue URI::InvalidURIError
    false
  end

  # Development, and native, the desktop app's own overbee on this machine,
  # have no sign in: every browser and rbbot CLI is the local user. Native
  # only answers this machine (Middleware::LoopbackOnly).
  def self.open?
    Rails.env.development? || Rails.env.native?
  end

  def self.local_user
    User.find_or_create_by!(sub: "development") do |user|
      user.assign_attributes(name: "Developer", email: "dev@localhost", role: "admin")
    end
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
    config.autoload_lib(ignore: %w[assets tasks middleware rbbot/skills rbbot/ext rbbot/resident/server.rb rbbot/resident/client.rb])

    # Configuration for the application, engines, and railties goes here.
    #
    # These settings can be overridden in specific environments using the files
    # in config/environments, which are processed later.
    #
    # config.time_zone = "Central Time (US & Canada)"
    # config.eager_load_paths << Rails.root.join("extras")

    # Each terminal emulator is one self-contained directory. See emulators/.
    config.assets.paths << Rails.root.join("emulators")

    # rbbot's replies run in a thread pool of the one Puma process, and reach
    # the page over Action Cable's in-process adapter (see config/cable.yml).
    # A Claude chat's reply that waits on my approval keeps its thread for as
    # long as I'm away, hours maybe (see ClaudeReply), so the pool has room
    # for a few of those beyond the threads replies that are going need.
    # Uploads are served by UploadsController, behind sign-in, not Active
    # Storage's own public routes
    config.active_storage.draw_routes = false
    # Uploads are kept as they are: nothing reads them after, as there's no
    # image library to, and no previews or variants are made
    config.active_storage.analyzers = []
    config.active_storage.previewers = []

    config.active_job.queue_adapter = ActiveJob::QueueAdapters::AsyncAdapter.new(
      max_threads: ENV.fetch("RAILS_MAX_THREADS", 5).to_i + 5
    )

    # The connection checks the origin itself, as controllers do, since the
    # request's host and protocol aren't what the browser saw behind a proxy.
    config.action_cable.disable_request_forgery_protection = true

    # A SearXNG for web_search that needs no setting up in Settings (see
    # WebSearch), as the native environment's is, which the desktop app runs
    config.x.searxng_url = ENV["OVERBEE_SEARXNG_URL"].presence

    # Don't generate system test files.
    config.generators.system_tests = nil
  end
end
