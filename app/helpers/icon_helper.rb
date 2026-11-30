# Overbee's icons by name, in views and components alike (see Icons)
module IconHelper
  def icon(name, **attributes) = Icons.svg(name, **attributes)
end
