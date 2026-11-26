module Api
  # Run or Reject on a tool call waiting for my approval, as the web's
  class ToolCallsController < BaseController
    before_action :find_chat

    def approve
      decide("run")
    end

    def reject
      decide("reject", params[:reason])
    end

    private

    def decide(decision, reason = nil)
      call = @chat.tool_calls.find_by(id: params[:id]) or raise Error.new("There's no such tool call in this chat.", :not_found)
      raise Error.new("This chat is archived.", :conflict) if @chat.archived?
      require_enabled_host!
      raise Error.new("That's been answered already.", :conflict) unless @chat.decide!(call, decision, reason)
      log_activity((decision == "run") ? "approve" : "reject", chat: @chat.id, tool: call.name)
      render json: {tool_call: ChatPayload.tool_call(call.reload)}
    end
  end
end
