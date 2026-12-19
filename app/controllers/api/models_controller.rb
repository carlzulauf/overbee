module Api
  # The models a chat can be on, for rbbot --list-models
  class ModelsController < BaseController
    def index
      default = LlmModel.default
      render json: {models: LlmModel.pickable.map { model(it, default) }}
    end

    private

    def model(model, default)
      {
        slug: model.slug, name: model.display_name, model_id: model.model_id, server: model.model_server.name, kind: model.model_server.kind,
        context_length: model.effective_context_length, auto_compact_at: model.auto_compact_threshold, lint_mode: model.effective_lint_mode, input_price: model.input_price, output_price: model.output_price,
        tools: model.supports_tools, claude: model.model_server.claude?, default: model == default
      }
    end
  end
end
