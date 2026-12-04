# A widget's settings, as a form made from those its kind declares (see
# Widgets::Base.setting): a :text one is a text area, an :integer a number,
# one with choices a select (an array of them, or the name of the widget's
# method that gives them), and the rest text fields. One declared with
# field: :refresh is the machines page's refresh controls
# (RefreshSettingsComponent), its toggle the setting named by toggle:,
# which, as field: false, isn't a field of its own.
class WidgetSettingsComponent < ApplicationComponent
  def initialize(widget:)
    @widget = widget
  end

  def record = @widget.record

  def url = host_project_widget_path(@widget.project.host, @widget.project, record)

  # Its kind's own settings, then the width every widget has
  def settings
    options = @widget.class.setting_options.reject { |_, option| option[:field] == false }
    options.except(:width).merge(options.slice(:width))
  end

  def field_id(name) = "#{dom_id(record)}_#{name}"

  # Refresh controls have a label of their own on each input
  def labelled?(options) = options[:field] != :refresh

  def field(form, name, options)
    value = @widget.public_send(name)
    id = field_id(name)
    if options[:field] == :refresh
      refresh_field(name, options)
    elsif options[:choices]
      form.select(name, choices(options), {selected: value}, id:, class: "select w-full")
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

  # A setting's choices, or the widget's method that gives them
  def choices(options)
    choices = options[:choices]
    choices.is_a?(Symbol) ? @widget.public_send(choices) : choices
  end

  def refresh_field(name, options)
    toggle = options.fetch(:toggle)
    tag.div(class: "flex items-center gap-2", data: {controller: "refresh-field"}) do
      render RefreshSettingsComponent.new(controller: "refresh-field", name: @widget.card_title,
        enabled: @widget.public_send(toggle), seconds: @widget.public_send(name), min: options[:min], max: options[:max],
        toggle_name: "settings[#{toggle}]", seconds_name: "settings[#{name}]")
    end
  end
end
