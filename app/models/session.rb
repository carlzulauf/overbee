# A signed in browser and underbee's tokens for it. The cookie only holds its
# signed id, so the tokens never reach the browser.
class Session < ApplicationRecord
  belongs_to :user

  encrypts :access_token, :refresh_token

  def recheck_due?
    checked_at <= UnderbeeClient.recheck_minutes.minutes.ago
  end

  # Asks underbee whether the user still has access: :ok, :revoked when it
  # says they don't, or :unavailable when it couldn't say.
  def check!
    UnderbeeClient.check!(self).tap do |status|
      update!(checked_at: Time.current) if status == :ok
    end
  end

  def revoke!
    UnderbeeClient.revoke(refresh_token)
  end

  # Keeps the tokens from the token endpoint, which rotates the refresh token
  def update_tokens!(token_response)
    update!(
      access_token: token_response["access_token"],
      refresh_token: token_response["refresh_token"],
      expires_at: token_response["expires_in"].to_i.seconds.from_now,
    )
  end
end
