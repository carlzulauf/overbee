# A Claude server's account, as claude auth status last said: its plan,
# email, organization and when its login expires, or how to sign it in when
# it isn't. Then the rate limit windows its replies last reported, once
# there are any.
class ClaudeAccountComponent < ViewComponent::Base
  def initialize(server:)
    @server = server
    @status = server.auth_status
  end

  def signed_in?
    @status&.signed_in?
  end

  def expired?
    @status.login_expires_at&.past?
  end

  def expiry
    at = @status.login_expires_at or return "—"
    words = time_ago_in_words(at)
    tag.span(at.past? ? "#{words} ago" : "in #{words}", title: l(at, format: :long))
  end

  def usage_limits?
    @server.usage_limits.present?
  end
end
