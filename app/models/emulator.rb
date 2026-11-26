# A terminal emulator: one directory under emulators/ that implements the
# adapter contract. Nothing else in the app names a specific one.
class Emulator
  ROOT = Rails.root.join("emulators")

  # url and about are optional: where it comes from, and a line about it
  attr_reader :id, :label, :url, :about

  def self.all
    ROOT.glob("*/emulator.yml").sort.map do |path|
      config = YAML.safe_load_file(path)
      new(id: path.dirname.basename.to_s, label: config.fetch("label"), url: config["url"], about: config["about"])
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

  def initialize(id:, label:, url: nil, about: nil)
    @id, @label, @url, @about = id, label, url, about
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
