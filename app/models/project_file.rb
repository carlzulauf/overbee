# A file in a project's directory, on its host, for the Show file widget:
# found there with realpath, so it can't be outside the directory, even by a
# symlink, and read with head, up to a limit. #view says how it's shown, by
# its name: to show another kind of file, give it a view here and render
# that in Widgets::ShowFileComponent.
class ProjectFile
  # Problems finding or reading it, which the widget shows in its place
  Error = Class.new(StandardError)

  # Shown as text up to this, with a note that there's more
  TEXT_LIMIT = 512.kilobytes
  # Sent to the browser, for an image, video or page, up to this
  RAW_LIMIT = 50.megabytes
  # Images a browser shows by itself
  IMAGE = %r{\Aimage/(png|jpeg|gif|webp|avif|bmp|svg\+xml)\z}
  # Views by extension, for those a type doesn't settle
  EXTENSIONS = {
    ".md" => :markdown, ".markdown" => :markdown,
    ".json" => :json,
    ".html" => :html, ".htm" => :html
  }

  attr_reader :project, :path

  def initialize(project, path)
    @project, @path = project, path.to_s.strip
  end

  def name = File.basename(path)

  def host = project.host

  def content_type = Marcel::MimeType.for(name:)

  # How it's shown: :image, :video, :markdown, :json, :html, or :text,
  # which may be source code, highlighted, or turn out to be binary
  def view
    EXTENSIONS[File.extname(name).downcase] ||
      (:image if content_type.match?(IMAGE)) ||
      (:video if content_type.start_with?("video/")) ||
      :text
  end

  # Its full path on the host, once it's found to be a file in the
  # project's directory
  def location
    @location ||= begin
      raise Error, "Choose a file in the widget's settings" if path.blank?
      raise Error, "#{path} isn't relative to the project's directory" if path.start_with?("/", "~")
      directory = realpath(project.directory) or
        raise Error, "#{project.display_directory} can't be reached on #{host.name}"
      found = realpath(File.join(directory, path)) or
        raise Error, "There's no #{path} in #{project.display_directory}"
      raise Error, "#{path} is outside the project's directory" unless found.start_with?("#{directory}/")
      found
    end
  end

  def size
    @size ||= begin
      stat = host.run("stat", "-c", "%F|%s", "--", location)
      type, bytes = stat.output.strip.split("|")
      raise Error, "#{path} couldn't be read on #{host.name}" unless stat.success?
      raise Error, "#{path} isn't a file" unless type.to_s.start_with?("regular")
      bytes.to_i
    end
  end

  def truncated? = size > TEXT_LIMIT

  # Its text, up to TEXT_LIMIT, or nil when it's binary
  def text
    return @text if defined?(@text)
    bytes = read(TEXT_LIMIT)
    @text = (bytes.force_encoding(Encoding::UTF_8).scrub unless bytes.include?("\0"))
  end

  # All of it, for the browser, up to RAW_LIMIT
  def raw
    raise Error, "#{path} is over #{RAW_LIMIT / 1.megabyte} MB" if size > RAW_LIMIT
    read(size)
  end

  private

  def realpath(path)
    result = host.run("realpath", "-e", "--", path)
    result.output.strip.presence if result.success?
  end

  def read(bytes)
    return +"" if size.zero?
    result = host.run("head", "-c", bytes.to_s, "--", location, timeout: 60)
    raise Error, "#{path} couldn't be read on #{host.name}" unless result.success?
    result.output.b
  end
end
