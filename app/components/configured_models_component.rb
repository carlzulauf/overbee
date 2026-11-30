# An OpenRouter server's configured models, above its catalog: each with its
# pinned providers, context length and output price, and a button to remove
# it. Replaced whole when models are added or removed.
class ConfiguredModelsComponent < ApplicationComponent
  def initialize(server:)
    @server = server
  end

  def models
    @server.llm_models
  end

  def price(model)
    text = LlmModel.short_price(model.output_price)
    (text.nil? || text == "free") ? text : "#{text}/M out"
  end

  def price_title(model)
    model.providers.many? ? "Output price, per million tokens: the highest of its providers'" : "Output price, per million tokens"
  end
end
