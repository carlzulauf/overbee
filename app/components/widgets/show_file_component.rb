# A file in the project, shown as its view says (ProjectFile#view):
# source code highlighted by Rouge, plain text as it is, Markdown
# rendered, JSON pretty, HTML in a sandboxed frame, an image or a video,
# the last three from the widget's file address. Something that's binary
# otherwise is said to be, with a link to it. To show another kind of
# file, give it a view in ProjectFile, and a when here.
class Widgets::ShowFileComponent < Widgets::BaseComponent
  def file = widget.file

  # Shown from its text, which a binary file hasn't
  TEXT_VIEWS = %i[text markdown json]

  attr_reader :error

  def file_path = file_host_project_widget_path(host, project, widget.record)

  # Its view, :binary for text that isn't, or :error, with the problem
  # finding or reading it
  def view
    @view ||= begin
      # Finds it first, or says why it can't
      size = file.size
      if TEXT_VIEWS.include?(file.view)
        file.text.nil? ? :binary : file.view
      elsif size > ProjectFile::RAW_LIMIT
        raise ProjectFile::Error, "#{file.name} is over #{ProjectFile::RAW_LIMIT / 1.megabyte} MB"
      else
        file.view
      end
    rescue ProjectFile::Error => e
      @error = e.message
      :error
    end
  end

  def truncated? = TEXT_VIEWS.include?(view) && file.truncated?

  def markdown = Markdown.to_html(file.text, id: dom_id(widget.record), attachments: Attachments.new(project))

  def json
    pretty = begin
      JSON.pretty_generate(JSON.parse(file.text))
    rescue JSON::ParserError
      file.text
    end
    Markdown.highlight(pretty, "json")
  end

  # Highlighted, as Rouge guesses its language by its name, or plain
  def code
    lexer = Rouge::Lexer.guess_by_filename(file.name)
    Markdown.highlight(file.text, (lexer.tag unless lexer == Rouge::Lexers::PlainText))
  end

  def size = number_to_human_size(file.size)
end
