# A file in the project's directory, shown as what it is (see ProjectFile):
# source code highlighted, Markdown rendered, JSON pretty, HTML in a
# sandboxed frame, an image or a video as one
class Widgets::ShowFile < Widgets::Base
  self.title = "Show file"
  self.description = "A file in the project, shown as code, Markdown, JSON, a page, an image or a video"
  self.multiple = true
  self.lazy = true
  width 2

  setting :path, :string, label: "File", placeholder: "README.md", hint: "Relative to the project's directory"
  setting :title, :string, label: "Title", hint: "The file's name, if left empty"

  validates :path, length: {maximum: 1024}
  validate :relative_path

  def card_title = title.presence || (File.basename(path) if path.present?) || self.class.title

  def file = @file ||= ProjectFile.new(project, path.to_s)

  private

  def relative_path
    errors.add(:path, "is relative to the project's directory") if path.to_s.start_with?("/", "~")
  end
end
