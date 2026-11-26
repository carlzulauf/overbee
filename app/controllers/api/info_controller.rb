module Api
  # The API's version, and the oldest CLI it takes, which the CLI checks
  # before anything else, and whether it needs to sign in at all (not in
  # development or native, see Overbee.open?). It needs no sign in.
  class InfoController < BaseController
    skip_before_action :authenticate!

    def show
      render json: { name: "overbee", api: VERSION, min_cli: MIN_CLI, sign_in: !Overbee.open? }
    end
  end
end
