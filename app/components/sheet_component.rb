# A dialog as daisyUI's modal: a sheet from the bottom on phones, centered on
# larger screens, with its buttons in an actions slot. The page opens it with
# showModal(), and a click outside it closes it.
class SheetComponent < ApplicationComponent
  renders_one :actions

  def initialize(**attributes)
    @attributes = attributes
  end
end
