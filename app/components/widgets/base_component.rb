# What each widget kind's component has: the widget, its project and
# host, and its width, for rendering at each (see Widgets::Base)
class Widgets::BaseComponent < ApplicationComponent
  attr_reader :widget

  def initialize(widget:)
    @widget = widget
  end

  def project = widget.project

  def host = project.host

  def width = widget.width

  def wide? = width > 1
end
