# A Nerd Font the terminals can use, served from app/assets/fonts and declared
# in application.css under its family. Each device picks one.
class TerminalFont
  FALLBACKS = '"DejaVu Sans Mono", Menlo, Consolas, monospace'

  attr_reader :id, :label, :family

  def self.all
    @all ||= [
      new(id: "fira_code", label: "FiraCode", family: "Overbee FiraCode"),
      new(id: "ubuntu_mono", label: "Ubuntu Mono", family: "Overbee Ubuntu Mono"),
    ]
  end

  # [label, id] pairs, for a picker
  def self.choices
    all.map { |font| [font.label, font.id] }
  end

  # The first of these that exists, or the first font
  def self.pick(*ids)
    ids.filter_map { |id| all.detect { |font| font.id == id.to_s } }.first || all.first
  end

  def initialize(id:, label:, family:)
    @id, @label, @family = id, label, family
  end

  # The CSS font-family list, with fallbacks for while it loads or if it can't
  def stack
    %("#{family}", #{FALLBACKS})
  end
end
