# Enabling or disabling a model for the chat's picker, making it the
# default, and setting its slug and context length by hand. Turbo gets the
# model's row and its server's counts back, and the row of the model that
# was the default, when that's changed.
# An OpenRouter server's models are configured from its catalog instead, and
# removed.
class LlmModelsController < ApplicationController
  def update
    @model = LlmModel.find_by(id: params[:id]) or return head(:not_found)
    attributes = params.expect(llm_model: [:enabled, :context_length_override, :slug, :default_model])
    @undefaulted = LlmModel.find_by(default_model: true) if attributes[:default_model] == "1"
    @undefaulted = nil if @undefaulted == @model
    if @model.update(attributes)
      log_activity("update model", server: @model.model_server.name, model: @model.model_id, enabled: @model.enabled?)
    else
      flash.now[:alert] = "Couldn't save #{@model.model_id}: #{@model.errors.full_messages.to_sentence}"
      @model.restore_attributes
      @undefaulted = nil
    end
    respond_to do |format|
      format.turbo_stream
      format.html { redirect_to model_server_url(@model.model_server), alert: flash.now[:alert], status: :see_other }
    end
  end

  # Configures OpenRouter models, each with those of the providers chosen
  # that offer it pinned (see ModelServer#add_catalog_models)
  def create
    @server = ModelServer.find_by(id: params[:model_server_id]) or return head(:not_found)
    return head(:not_found) unless @server.openrouter?
    model_ids = Array(params[:model_ids]).compact_blank
    added = @server.add_catalog_models(model_ids, providers: Array(params[:providers]), zero_retention: params[:zero_retention] == "1")
    log_activity("add models", server: @server.name, models: added.map(&:label).join("; ")) if added.any?
    skipped = model_ids.size - added.size
    notice = ["Added #{helpers.pluralize(added.size, "model")}",
      ("skipped #{skipped} configured that way already, or not offered by those providers" if skipped.positive?)].compact.join(", ")
    respond_with_configured(notice)
  end

  # A chat whose model's removed keeps its name, and needs another picked
  def destroy
    model = LlmModel.find_by(id: params[:id]) or return head(:not_found)
    @server = model.model_server
    model.destroy!
    log_activity("remove model", server: @server.name, model: model.label)
    respond_with_configured("Removed #{model.display_name}")
  end

  private

  # Turbo gets the server's configured models, and its counts, back
  def respond_with_configured(notice)
    respond_to do |format|
      format.turbo_stream do
        flash.now[:notice] = notice
        render :configured
      end
      format.html { redirect_to model_server_url(@server), notice: notice, status: :see_other }
    end
  end
end
