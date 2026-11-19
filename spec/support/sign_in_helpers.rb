# Signing in through underbee, as the request specs do, and a CLI token for
# the rbbot CLI's API and cable
module SignInHelpers
  def sign_in(sub: "user-1", role: "admin")
    auth = OmniAuth::AuthHash.new(
      provider: "underbee", uid: sub,
      credentials: { token: "access", refresh_token: "refresh", expires_in: 3600 },
      extra: { raw_info: { "name" => "Carl", "email" => "carl@example.com", "role" => role } },
    )
    OmniAuth.config.test_mode = true
    OmniAuth.config.mock_auth[:underbee] = auth
    Rails.application.env_config["omniauth.auth"] = auth
    get "/auth/underbee/callback"
  end

  def cli_user
    @cli_user ||= User.find_or_create_by!(sub: "user-1") { it.update!(name: "Carl", role: "admin") }
  end

  # A token for the CLI, signed in as cli_user
  def cli_token(machine: "frix")
    @cli_token ||= CliToken.issue!(cli_user, machine).last
  end

  def bearer(token = cli_token)
    { "Authorization" => "Bearer #{token}" }
  end
end

RSpec.configure do |config|
  config.include SignInHelpers, type: :request
  config.include SignInHelpers, type: :channel
end
