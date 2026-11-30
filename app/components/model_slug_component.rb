# A model's slug, which the rbbot CLI picks it by (rbbot --model <slug>),
# as a button opening a form to change it
class ModelSlugComponent < ApplicationComponent
  def initialize(model:)
    @model = model
  end

  def menu_id
    dom_id(@model, :slug)
  end
end
