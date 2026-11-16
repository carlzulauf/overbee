# Run or Reject on a tool call waiting for my approval. Once nothing else in
# the chat waits, the reply carries on.
class ToolCallsController < ApplicationController
  include ChatScoped

  before_action :find_chat
  before_action :find_tool_call

  def approve
    decide("run")
  end

  def reject
    decide("reject", params[:reason])
  end

  private

  def find_tool_call
    @tool_call = @chat.tool_calls.find_by(id: params[:id]) or head(:not_found)
  end

  def decide(decision, reason = nil)
    return redirect_to_chat(alert: "This chat is archived") if @chat.archived?
    if @chat.decide!(@tool_call, decision, reason)
      log_activity(decision == "run" ? "approve" : "reject", chat: @chat.id, tool: @tool_call.name)
      redirect_to_chat
    else
      redirect_to_chat(alert: "That's been answered already")
    end
  end
end
