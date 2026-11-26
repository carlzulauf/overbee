module Api
  # rbbot --logout: the token it's called with is revoked
  class TokensController < BaseController
    def destroy
      return render_error("Not signed in with a token.", :unauthorized) unless @current_token
      @current_token.destroy!
      log_activity("logout")
      head :no_content
    end
  end
end
