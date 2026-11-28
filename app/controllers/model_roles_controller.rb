# Picks the default model, which a new chat starts on, and the summarizer,
# which writes chats' titles, from the Models page (ModelRolesComponent).
# Blank picks none. Each is a flag on one model at most (see LlmModel).
class ModelRolesController < ApplicationController
  def update
    LlmModel.transaction do
      pick(:default_model, LlmModel.pickable, params[:default_model_id]) if params.key?(:default_model_id)
      pick(:summarizer_model, LlmModel.where(missing: false), params[:summarizer_model_id]) if params.key?(:summarizer_model_id)
    end
    log_activity("pick models", default: LlmModel.find_by(default_model: true)&.label, summarizer: LlmModel.summarizer&.label)
    redirect_back_or_to models_url, notice: "Saved the chat models", status: :see_other
  end

  private

  # The model with the id, if it's one of these, or none
  def pick(flag, models, id)
    model = models.find_by(id: id.presence)
    LlmModel.where(flag => true).where.not(id: model&.id).update_all(flag => false, :updated_at => Time.current)
    model&.update!(flag => true)
  end
end
