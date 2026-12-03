# A kind of widget for a project's page. Each declares:
#
#   self.title = "PRs to review"  # what the cog menu and its card call it
#   self.description = "…"        # the cog menu's hint
#   self.default = true           # put on a project's page to begin with
#   self.multiple = true          # a page can have more than one
#   self.lazy = true              # slow to render: loaded after the page,
#                                 # in its own frame, with a refresh button
#   width 2                       # the columns it starts with, 1 to 3
#   setting :limit, :integer, default: 10, label: "Show at most", min: 1
#
# Settings are ActiveModel attributes, so they're cast and validated as a
# model's are, and its settings form is made from them (as their type: a
# :string is a text field, :text a text area, :integer a number). Width
# is every widget's. A kind that can't be on some projects says why in
# unavailable_reason(project).
#
# Its component, Widgets::<Kind>Component, takes it as widget: and renders
# at each width, as the page's grid gives it 1 to 3 columns from lg up
# (and a whole row below that).
class Widgets::Base
  include ActiveModel::Model
  include ActiveModel::Attributes

  WIDTHS = 1..3

  # Only on the class: a widget's own title is a setting, for some
  class_attribute :title, :description, instance_accessor: false
  class_attribute :default, :multiple, :lazy, instance_accessor: false, default: false
  class_attribute :setting_options, instance_writer: false, default: {}

  def self.kind = name.demodulize.underscore

  # A :text setting is a string, in a text area
  def self.setting(name, type, label:, default: nil, **options)
    attribute name, (type == :text) ? :string : type, default: default
    self.setting_options = setting_options.merge(name => {type:, label:, **options})
  end

  # The columns it starts with. It's a setting like any other after that.
  def self.width(columns)
    setting :width, :integer, default: columns, label: "Width", hint: "On a wide screen. A narrow one has a column.",
      choices: WIDTHS.map { ["#{it} #{"column".pluralize(it)}", it] }
  end

  width 1
  validates :width, inclusion: {in: WIDTHS, message: "is 1, 2 or 3 columns"}

  # Why it can't be on the project's page, or nil when it can
  def self.unavailable_reason(project) = nil

  # Why it can't be added to the page again: a single one already there
  def self.already_on(project)
    "Already on this page" if !multiple && project.widgets.exists?(kind:)
  end

  attr_reader :project, :record

  def initialize(project:, record: nil, settings: {})
    @project, @record = project, record
    super(settings.to_h.stringify_keys.slice(*self.class.attribute_names))
  end

  # Its settings, as they're stored
  def settings = attributes.as_json

  # What its card calls it: a title setting, if it has one and it's filled in
  def card_title = (title if respond_to?(:title)).presence || self.class.title

  def component = "#{self.class.name}Component".constantize.new(widget: self)

  # What the page renders for it: its component, or for a lazy kind, its
  # card, to load the component into
  def page_card = self.class.lazy ? WidgetCardComponent.new(widget: self, lazy: true) : component

  def unavailable_reason = self.class.unavailable_reason(project)
end
