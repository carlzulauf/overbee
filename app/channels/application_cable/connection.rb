module ApplicationCable
  # A signed-in browser's cable, identified by the same session cookie
  # ApplicationController reads. Other sites' pages and signed-out browsers
  # are turned away.
  class Connection < ActionCable::Connection::Base
    identified_by :current_user

    def connect
      reject_unauthorized_connection unless Overbee.same_origin?(request)
      self.current_user = find_user || reject_unauthorized_connection
    end

    private

    def find_user
      id = cookies.signed[ApplicationController::SESSION_COOKIE]
      id && Session.includes(:user).find_by(id: id)&.user
    end
  end
end
