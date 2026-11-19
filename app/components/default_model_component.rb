# The star making a model the default, which a new chat starts on, filled in
# on the one that is. Only a model that can be picked can be made the default.
class DefaultModelComponent < ViewComponent::Base
  # Heroicons' star
  STAR = "M11.48 3.499a.562.562 0 0 1 1.04 0l2.125 5.111a.563.563 0 0 0 .475.345l5.518.442c.499.04.701.663.321.988l-4.204 3.602a.563.563 0 0 0-.182.557l1.285 5.385a.562.562 0 0 1-.84.61l-4.725-2.885a.562.562 0 0 0-.586 0L6.982 20.54a.562.562 0 0 1-.84-.61l1.285-5.386a.562.562 0 0 0-.182-.557l-4.204-3.602a.562.562 0 0 1 .321-.988l5.518-.442a.563.563 0 0 0 .475-.345L11.48 3.5Z"

  def initialize(model:)
    @model = model
  end

  def call
    if @model.default_model?
      tag.span(star(filled: true), title: "Default", role: "img", aria: { label: "#{@model.display_name} is the default model" },
        class: "btn btn-ghost btn-sm btn-square pointer-events-none text-warning")
    elsif @model.pickable?
      button_to star(filled: false), llm_model_path(@model), method: :patch, params: { llm_model: { default_model: "1" } },
        title: "Make Default", aria: { label: "Make #{@model.display_name} the default model" },
        class: "btn btn-ghost btn-sm btn-square opacity-40 hover:opacity-100 hover:text-warning", form: { class: "contents" }
    else
      tag.button(star(filled: false), type: "button", disabled: true, title: "Enable it to make it the default",
        aria: { label: "Enable #{@model.display_name} to make it the default model" }, class: "btn btn-ghost btn-sm btn-square")
    end
  end

  private

  def star(filled:)
    tag.svg(tag.path(d: STAR), aria: { hidden: true }, class: "size-5", viewBox: "0 0 24 24", fill: filled ? "currentColor" : "none",
      stroke: "currentColor", "stroke-width": "1.5", "stroke-linejoin": "round")
  end
end
