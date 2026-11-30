# One of a server's models: a toggle putting it in the chat's model picker,
# its slug, the star making it the default, and its context length, which
# can be set by hand
class LlmModelRowComponent < ApplicationComponent
  def initialize(model:)
    @model = model
  end

  def menu_id
    dom_id(@model, :context)
  end

  # What the filter box matches
  def search_text
    [@model.model_id, @model.name, @model.slug].compact.join(" ").downcase
  end

  def length_label
    length = @model.effective_context_length
    return LlmModel.short_tokens(length) if length
    @model.max_context_length ? "max #{LlmModel.short_tokens(@model.max_context_length)}" : "—"
  end

  def length_title
    if @model.context_length_override then "Set by hand"
    elsif @model.context_length then "From the server"
    elsif @model.max_context_length then "The model's maximum. The length the server uses isn't known until the model has been loaded, or it's set by hand."
    else "Unknown, until set by hand"
    end
  end
end
