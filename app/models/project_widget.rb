# A widget on a project's page: its kind (one of Widgets.kinds), its place
# among the project's others, and its settings, which its kind declares. The
# kind does the rest, as #widget.
class ProjectWidget < ApplicationRecord
  belongs_to :project

  attribute :settings, :json, default: -> { {} }

  scope :ordered, -> { order(:position, :id) }

  validates :kind, inclusion: {in: ->(_) { Widgets.kinds.keys }}
  validate :settings_valid, if: :kind_class
  validate :addable, on: :create, if: :kind_class

  before_create :place_last
  # With its kind's defaults, so a change to them doesn't change those placed
  before_create { self.settings = widget.settings }

  def kind_class = Widgets.find(kind)

  # The widget itself, with its settings
  def widget
    @widget ||= kind_class.new(project:, record: self, settings: settings || {})
  end

  # Takes the settings from a form, keeping only those its kind has, and
  # saves them if they're valid
  def update_settings(params)
    @widget = nil
    candidate = kind_class.new(project:, record: self, settings: (settings || {}).merge(params.to_h.stringify_keys))
    self.settings = candidate.settings
    @widget = candidate
    save
  end

  # Swaps places with the widget before it (-1) or after it (1)
  def move!(direction)
    siblings = project.widgets.ordered.to_a
    index = siblings.index(self)
    other_index = index + direction.to_i.clamp(-1, 1)
    return if other_index.negative? || other_index >= siblings.size || other_index == index
    siblings[index], siblings[other_index] = siblings[other_index], siblings[index]
    transaction do
      siblings.each_with_index { |widget, position| widget.update_column(:position, position) }
    end
  end

  private

  def place_last
    self.position = (project.widgets.maximum(:position) || -1) + 1
  end

  def settings_valid
    candidate = @widget || widget
    candidate.validate
    candidate.errors.each { |error| errors.add(:settings, "#{error.attribute.to_s.humanize} #{error.message}") }
  end

  # Unavailable kinds can't be added, and single ones only once
  def addable
    reason = kind_class.unavailable_reason(project) || (kind_class.already_on(project) if project)
    errors.add(:kind, reason) if reason
  end
end
