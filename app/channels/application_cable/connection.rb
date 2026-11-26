module ApplicationCable
  # A signed-in browser's cable, identified by the same session cookie
  # ApplicationController reads. Other sites' pages and signed-out browsers
  # are turned away.
  #
  # Or the rbbot CLI's, by its token (CliToken) as a bearer. A page can't
  # set a header on a WebSocket, so a cable with one isn't a page's, and the
  # origin check, which is there for other sites' pages, doesn't apply.
  class Connection < ActionCable::Connection::Base
    identified_by :current_user

    def connect
      if (token = bearer_token)
        self.current_user = CliToken.authenticate(token)&.user || reject_unauthorized_connection
      else
        # the CLI on an overbee with no sign in sends no token, and no origin
        reject_unauthorized_connection unless Overbee.same_origin?(request) || (Overbee.open? && request.origin.nil?)
        self.current_user = find_user || (Overbee.open? && Overbee.local_user) || reject_unauthorized_connection
      end
    end

    private

    def find_user
      id = cookies.signed[ApplicationController::SESSION_COOKIE]
      id && Session.includes(:user).find_by(id: id)&.user
    end

    def bearer_token
      request.authorization.to_s[/\ABearer (\S+)\z/, 1]
    end
  end
end
