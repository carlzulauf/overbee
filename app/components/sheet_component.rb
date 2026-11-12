# A dialog that slides up from the bottom, as daisyUI's modal, with its buttons
# in an actions slot. The page opens it with showModal().
class SheetComponent < ViewComponent::Base
  renders_one :actions

  def initialize(tall: false, **attributes)
    @tall, @attributes = tall, attributes
  end
end
