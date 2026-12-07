# Downloads the video at a link with yt-dlp, on overbee's own machine, into
# a directory: a tweet's, a Facebook post's, a YouTube video's or short's,
# and those of the many other sites yt-dlp knows (Instagram, TikTok, Reddit,
# Vimeo, Bluesky…). It's the best one up to 1080p, as an MP4 that plays in
# a browser when the site has one. Each line yt-dlp writes goes to the
# block, with the percentage done when it says, and an Error says what went
# wrong, from yt-dlp's own errors.
#
#   files = VideoDownloader.new(url).download(dir) { |line, percent| … }
#
# yt-dlp is the machine's own, or the package's (flake.nix's tools), with
# its ffmpeg to put video and audio together.
class VideoDownloader
  class Error < StandardError; end

  COMMAND = "yt-dlp"
  # How long a download has, before it's stopped
  TIMEOUT = 30.minutes
  # The most a tweet with many videos, or a playlist, downloads
  MAX_ITEMS = 10
  # What's left of yt-dlp's output in an error, when it hasn't said ERROR,
  # which ends with how it exited
  ERROR_LINES = 5
  # Files yt-dlp is still writing, or left
  PARTIAL = /\.(part|ytdl|temp)\z|\.part-Frag\d+/

  attr_reader :url

  def initialize(url)
    @url = url
  end

  # Whether there's a yt-dlp to run, which is looked for once
  def self.available?
    return @available unless @available.nil?
    @available = ENV.fetch("PATH", "").split(File::PATH_SEPARATOR).any? { File.executable?(File.join(it, COMMAND)) }
  end

  def self.reset! = @available = nil

  def command(dir)
    [
      COMMAND, "--ignore-config", "--newline", "--no-mtime",
      "--playlist-items", "1:#{MAX_ITEMS}",
      "--format", "bv*+ba/b",
      "--format-sort", "res:1080,vcodec:h264,acodec:aac,ext:mp4:m4a",
      "--merge-output-format", "mp4",
      "--trim-filenames", "120",
      "--paths", dir,
      "--output", "%(title).80B [%(id)s].%(ext)s",
      "--", url
    ]
  end

  # The files it downloaded into dir, an Error if there are none
  def download(dir, &block)
    output = run(command(dir), &block)
    files = Dir.children(dir).reject { it.match?(PARTIAL) || it.start_with?(".") }.sort.map { File.join(dir, it) }
    files.select! { File.file?(it) && File.size(it).positive? }
    raise Error, error_from(output) if files.empty?
    files
  end

  private

  # yt-dlp's output, each line given to the block as it comes. It's stopped
  # after TIMEOUT, with the processes it started.
  def run(argv)
    lines = []
    Open3.popen2e(*argv, pgroup: true) do |stdin, out, wait|
      stdin.close
      timer = Thread.new do
        sleep TIMEOUT
        Process.kill("TERM", -wait.pid)
        lines << "ERROR: Stopped after #{TIMEOUT.inspect}"
      rescue Errno::ESRCH
        nil
      end
      out.each_line do |line|
        line = line.scrub.chomp
        lines << line
        lines.shift if lines.size > 200
        yield line, percent(line) if block_given?
      end
      status = wait.value
      timer.kill
      lines << "yt-dlp exited with #{status.exitstatus || status}" unless status.success?
    end
    lines
  rescue Errno::ENOENT
    raise Error, "#{COMMAND} isn't installed"
  end

  def percent(line)
    line[/\A\[download\]\s+(\d+(?:\.\d+)?)%/, 1]&.to_f
  end

  def error_from(lines)
    errors = lines.grep(/\AERROR:/).map { it.delete_prefix("ERROR: ").strip }.uniq
    errors = lines.last(ERROR_LINES) if errors.empty?
    errors.join("\n").presence || "yt-dlp didn't download anything"
  end
end
