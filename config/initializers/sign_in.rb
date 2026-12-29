# Signing in with underbee. Named to load after settings.rb.

# openid_connect's discovery assumes https, so a local underbee needs http.
SWD.url_builder = URI::HTTP if UNDERBEE[:issuer].start_with?("http:")

Rails.application.config.middleware.use OmniAuth::Builder do
  provider :openid_connect,
    name: :underbee,
    issuer: UNDERBEE[:issuer],
    discovery: true,
    response_type: :code,
    pkce: true,
    scope: %i[openid profile email api],
    client_options: {
      identifier: UNDERBEE[:client_id],
      secret: UNDERBEE[:client_secret],
      redirect_uri: "#{OVERBEE[:urls].first}/auth/underbee/callback"
    },
    # A sign-in stays on the URL it started from. Replaced rather than
    # mutated, so concurrent sign-ins on two URLs can't share a redirect URI.
    setup: ->(env) {
      strategy = env["omniauth.strategy"]
      origin = Overbee.origin_for(Rack::Request.new(env))
      strategy.options[:client_options] =
        strategy.options[:client_options].merge(redirect_uri: "#{origin}/auth/underbee/callback")
    }
end

OmniAuth.config.full_host = ->(env) { Overbee.origin_for(Rack::Request.new(env)) }
# failures go to /auth/failure rather than raising, as they would in development
OmniAuth.config.failure_raise_out_environments = []
# Into Rails' log, rather than its own on STDOUT, which filled the specs'
# output with a line for every sign-in
OmniAuth.config.logger = Rails.logger

# A browser on a machine's dotless name signs in to underbee on that name too,
# as a localhost underbee shares overbee's machine, so its cookies stay on the
# one host. Overbee itself still talks to underbee at the issuer.
module UnderbeeOnMachineName
  def discover!
    super
    endpoint = URI(client_options.authorization_endpoint)
    return unless OVERBEE[:machine_names] && endpoint.host == "localhost"
    endpoint.host = URI(Overbee.origin_for(request)).host
    client_options.authorization_endpoint = endpoint.to_s
  end
end
OmniAuth::Strategies::OpenIDConnect.prepend(UnderbeeOnMachineName)
