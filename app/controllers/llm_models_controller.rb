# Enabling or disabling a model for the chat's picker, and setting its context
# length by hand. Turbo gets the model's row and its server's counts back.
class LlmModelsController < ApplicationController
  def update
    @model = LlmModel.find_by(id: params[:id]) or return head(:not_found)
    attributes = params.expect(llm_model: [:enabled, :context_length_override])
    if @model.update(attributes)
      log_activity("update model", server: @model.model_server.name, model: @model.model_id, enabled: @model.enabled?)
    else
      flash.now[:alert] = "Couldn't save #{@model.model_id}: #{@model.errors.full_messages.to_sentence}"
      @model.restore_attributes
    end
    respond_to do |format|
      format.turbo_stream
      format.html { redirect_to model_server_url(@model.model_server), alert: flash.now[:alert], status: :see_other }
    end
  end
end
