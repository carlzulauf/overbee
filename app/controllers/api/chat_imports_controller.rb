module Api
  # A chat sent from another overbee (see ChatTransfer), taken in as a new
  # chat here. The sender's signed in by the machine's transfer token, which
  # it read over SSH, as me, or else as the CLI is.
  class ChatImportsController < BaseController
    def create
      # As it was sent: params would make its JSON columns, and empty arrays, something else
      payload = JSON.parse(request.raw_post).fetch("transfer") { raise Error.new("No chat was sent.", :bad_request) }
      chat = ChatTransfer.import!(payload)
      render json: ChatTransfer.receipt(chat), status: :created
    rescue JSON::ParserError
      raise Error.new("What was sent isn't JSON.", :bad_request)
    rescue ChatTransfer::Error => e
      raise Error, e.message
    end

    private

    def authenticate!
      token = request.authorization.to_s[/\ABearer (\S+)\z/, 1]
      return if ChatTransfer.valid_token?(token)
      super
    end
  end
end
