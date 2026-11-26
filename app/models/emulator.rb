# A terminal emulator: one directory under emulators/ that implements the
# adapter contract. Nothing else in the app names a specific one.
class Emulator
  ROOT = Rails.root.join("emulators")

  attr_reader :id, :label

  def self.all
    ROOT.glob("*/emulator.yml").sort.map do |path|
      new(id: path.dirname.basename.to_s, label: YAML.safe_load_file(path).fetch("label"))
    end
  end

  # [label, id] pairs, for a picker
  def self.choices
    all.map { |emulator| [emulator.label, emulator.id] }
  end

  def self.find(id)
    all.detect { |emulator| emulator.id == id.to_s }
  end

  # The first of these that still exists, so removing an emulator can't strand
  # a device that had chosen it
  def self.pick(*choices)
    [*choices, OVERBEE[:default_emulator]].filter_map { |id| find(id) }.first || all.first
  end

  def initialize(id:, label:)
    @id, @label = id, label
  end

  def to_param
    id
  end

  def adapter_module
    "emulators/#{id}/adapter"
  end

  def stylesheet
    "#{id}/adapter"
  end
end
