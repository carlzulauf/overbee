# A widget's settings, as a form made from those its kind declares (see
# Widgets::Base.setting): a :text one is a text area, an :integer a number,
# one with choices a select, and the rest text fields
class WidgetSettingsComponent < ApplicationComponent
  def initialize(widget:)
    @widget = widget
  end

  def record = @widget.record

  def url = host_project_widget_path(@widget.project.host, @widget.project, record)

  # Its kind's own settings, then the width every widget has
  def settings
    options = @widget.class.setting_options
    options.except(:width).merge(options.slice(:width))
  end

  def field_id(name) = "#{dom_id(record)}_#{name}"

  def field(form, name, options)
    value = @widget.public_send(name)
    id = field_id(name)
    if options[:choices]
      form.select(name, options[:choices], {selected: value}, id:, class: "select w-full")
    else
      case options[:type]
      when :text
        form.text_area(name, value:, id:, rows: options[:rows] || 6, placeholder: options[:placeholder], class: "textarea w-full font-mono text-sm")
      when :integer
        form.number_field(name, value:, id:, min: options[:min], max: options[:max], class: "input w-full")
      else
        form.text_field(name, value:, id:, placeholder: options[:placeholder], class: "input w-full")
      end
    end
  end
end
