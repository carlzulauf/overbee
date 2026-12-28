require "active_support/core_ext/integer/time"
require_relative "../../lib/middleware/loopback_only"

# The desktop app's own overbee, on this machine alone (bin/server): as fast
# as production, with no reloading and everything loaded up front, but with
# no sign in, as in development (see Overbee.open?). So it only answers
# loopback requests that came straight here, and config/puma.rb stops it if
# it's bound anywhere else. Its database is its own (config/database.yml).
Rails.application.configure do
  config.enable_reloading = false
  config.eager_load = true
  config.consider_all_requests_local = false
  config.action_controller.perform_caching = true
  config.cache_store = :memory_store

  config.middleware.insert_before 0, Middleware::LoopbackOnly

  # Its own secret, made the first time, like development's
  # tmp/local_secret.txt, rather than production's credentials. The package
  # keeps it, and the database (config/database.yml), in OVERBEE_DATA_DIR,
  # since its Rails.root is in the store; a checkout keeps them in its own.
  data_dir = ENV["OVERBEE_DATA_DIR"].presence
  secret = data_dir ? Pathname(data_dir).join("secret_key_base") : Rails.root.join("tmp/native_secret.txt")
  unless ENV["SECRET_KEY_BASE"] || secret.exist?
    secret.dirname.mkpath
    File.write(secret, SecureRandom.hex(64), perm: 0o600)
  end
  config.secret_key_base = ENV["SECRET_KEY_BASE"] || secret.read

  # Propshaft serves the assets from their sources, by their digests, so
  # there's no precompiling into public/assets (which development would then
  # serve too). The load path is read once, as nothing changes under it.
  config.assets.server = true
  config.assets.sweep_cache = false
  config.public_file_server.headers = {"cache-control" => "public, max-age=#{1.year.to_i}"}

  # To stdout, as production's, which the desktop app writes to its log
  config.log_tags = [:request_id]
  config.logger = ActiveSupport::TaggedLogging.logger($stdout)
  config.log_level = ENV.fetch("RAILS_LOG_LEVEL", "info")
  config.silence_healthcheck_path = "/up"
  config.active_support.report_deprecations = false
  config.i18n.fallbacks = true
  config.active_record.dump_schema_after_migration = false
  config.active_record.attributes_for_inspect = [:id]

  config.hosts = YAML.safe_load(ERB.new(File.read(Rails.root.join("config/overbee.yml"))).result, aliases: true)
    .dig("native", "urls").map { |url| URI(url).host }
  # A chat sent from another overbee comes through an SSH tunnel, with its
  # port as the host, and has a token, which no page rebinding a name has
  config.host_authorization = {exclude: ->(request) { request.path.in?(["/up", "/api/chat_imports"]) }}

  # web_search's SearXNG, on this machine, which the desktop app starts beside
  # this server when none answers there (nix/searxng.nix), unless one's set
  # up in Settings
  config.x.searxng_url = ENV["OVERBEE_SEARXNG_URL"].presence ||
    "http://127.0.0.1:#{ENV.fetch("OVERBEE_SEARXNG_PORT", "8888")}"

  # Uploads (config/storage.yml)
  config.active_storage.service = :local
end
