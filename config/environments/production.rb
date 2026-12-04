require "active_support/core_ext/integer/time"

Rails.application.configure do
  # Settings specified here will take precedence over those in config/application.rb.

  # Code is not reloaded between requests.
  config.enable_reloading = false

  # Eager load code on boot for better performance and memory savings (ignored by Rake tasks).
  config.eager_load = true

  # Full error reports are disabled.
  config.consider_all_requests_local = false

  # Turn on fragment caching in view templates.
  config.action_controller.perform_caching = true

  # Cache assets for far-future expiry since they are all digest stamped.
  config.public_file_server.headers = {"cache-control" => "public, max-age=#{1.year.to_i}"}

  # Enable serving of images, stylesheets, and JavaScripts from an asset server.
  # config.asset_host = "http://assets.example.com"

  # Served at both https://overbee.mrks.io and http://nax:3336, so not force_ssl
  # or assume_ssl. force_ssl marks the Rails session cookie Secure on every
  # request, which would break the OmniAuth state cookie on http://nax. This
  # gives https requests Secure cookies and HSTS, and leaves http ones alone.
  # request.ssl? relies on the X-Forwarded-Proto that dokku's nginx sends.
  config.middleware.insert_before 0, ActionDispatch::SSL,
    redirect: {exclude: ->(request) { !request.ssl? }}

  # Skip http-to-https redirect for the default health check endpoint.
  # config.ssl_options = { redirect: { exclude: ->(request) { request.path == "/up" } } }

  # Log to STDOUT with the current request id as a default log tag.
  config.log_tags = [:request_id]
  config.logger = ActiveSupport::TaggedLogging.logger($stdout)

  # Change to "debug" to log everything (including potentially personally-identifiable information!).
  config.log_level = ENV.fetch("RAILS_LOG_LEVEL", "info")

  # Prevent health checks from clogging up the logs.
  config.silence_healthcheck_path = "/up"

  # Don't log any deprecations.
  config.active_support.report_deprecations = false

  # Replace the default in-process memory cache store with a durable alternative.
  # config.cache_store = :mem_cache_store

  # Enable locale fallbacks for I18n (makes lookups for any locale fall back to
  # the I18n.default_locale when a translation cannot be found).
  config.i18n.fallbacks = true

  # Do not dump schema after migrations.
  config.active_record.dump_schema_after_migration = false

  # Only use :id for inspections in production.
  config.active_record.attributes_for_inspect = [:id]

  # Only the configured URLs, plus the health check
  config.hosts = YAML.safe_load(ERB.new(File.read(Rails.root.join("config/overbee.yml"))).result, aliases: true)
    .dig("production", "urls").map { |url| URI(url).host }
  # A chat sent from another overbee comes through an SSH tunnel, with its
  # port as the host, and bin/deploy_from_chat's wake comes from `bin/rails
  # chat:wake` on this machine, to localhost (see ChatWake). Each has a
  # token, which no page rebinding a name has.
  config.host_authorization = {exclude: ->(request) { request.path.in?(["/up", "/api/chat_imports", "/api/chat_wakes"]) }}

  # Uploads (config/storage.yml)
  config.active_storage.service = :local
end
