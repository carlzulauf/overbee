# One of a server's models: a toggle putting it in the chat's model picker,
# its slug, the star making it the default, and its context length, which
# can be set by hand, with when its chats are compacted by themselves (see
# LlmModel#auto_compact_threshold), which can be too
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

  # "1M · compacts at 400k"
  def length_label
    threshold = @model.auto_compact_threshold
    [length_text, ("compacts at #{LlmModel.short_tokens(threshold)}" if threshold)].compact.join(" · ")
  end

  def length_text
    length = @model.effective_context_length
    return LlmModel.short_tokens(length) if length
    @model.max_context_length ? "max #{LlmModel.short_tokens(@model.max_context_length)}" : "—"
  end

  # The threshold the rule gives, for the field's placeholder
  def default_threshold
    default = @model.default_auto_compact_at
    default ? "#{LlmModel.short_tokens(default)} by default" : "tokens"
  end

  # The lint modes, after the default, which is blank: every model's, as
  # the settings page sets it
  def lint_mode_options
    default = Rbbot::LintMode::LABELS[Setting.lint_mode]
    [["Default (#{default.downcase})", ""], *Rbbot::LintMode::ALL.map { [Rbbot::LintMode::LABELS[it], it] }]
  end

  def length_title
    if @model.context_length_override then "Set by hand"
    elsif @model.context_length then "From the server"
    elsif @model.max_context_length then "The model's maximum. The length the server uses isn't known until the model has been loaded, or it's set by hand."
    else "Unknown, until set by hand"
    end
  end
end
