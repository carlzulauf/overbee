# Talks to underbee's token endpoint and session API with a user's tokens
class UnderbeeClient < ProviderClient
  # Only kept once underbee answers, so a failed fetch is tried again
  def self.discovery
    @discovery ||= get_json(URI("#{UNDERBEE[:issuer]}/.well-known/openid-configuration"))
      .then { |result| result.body.presence if result.status == 200 }
  end

  def self.recheck_minutes
    UNDERBEE[:recheck_minutes]
  end

  # Checks the session API, refreshing and retrying once on a 401. Access is
  # :revoked on a 401 or 403, or when the user is no longer a global admin,
  # and :unavailable when underbee is down or erroring. The API can answer
  # 200 for someone who merely has access to the app, so the role is read.
  def self.check!(session)
    result = check_session(session.access_token)
    if result.status == 401
      refreshed = refresh(session.refresh_token)
      if refreshed.status == 200
        session.update_tokens!(refreshed.body)
        result = check_session(session.access_token)
      elsif refreshed.unavailable?
        # a refresh that never got an answer says nothing about access
        result = refreshed
      end
    end

    if result.status == 200
      user = result.body["user"]
      session.user.update!(name: user["name"], email: user["email"], role: user["role"])
      session.user.admin? ? :ok : :revoked
    elsif result.status.in?([401, 403])
      :revoked
    else
      :unavailable
    end
  end

  def self.check_session(access_token)
    get_json(URI("#{UNDERBEE[:issuer]}/api/v1/session"), "Authorization" => "Bearer #{access_token}")
  end

  # A new access token, and a new refresh token, as they're rotated on use
  def self.refresh(refresh_token)
    post_form(discovery&.dig("token_endpoint"), grant_type: "refresh_token", refresh_token: refresh_token)
  end

  # Refresh tokens never expire on their own, so signing out revokes them
  def self.revoke(refresh_token)
    post_form(discovery&.dig("revocation_endpoint"), token: refresh_token, token_type_hint: "refresh_token")
  end

  def self.post_form(url, form)
    super(url, form, basic_auth: [UNDERBEE[:client_id], UNDERBEE[:client_secret]])
  end
end
