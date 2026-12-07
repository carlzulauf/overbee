# A box to paste a link into, whose video is downloaded into the project's
# files, without a model: a tweet's, a Facebook post's, a YouTube video's
# or short's, or another site's yt-dlp knows (see VideoDownload). It lists
# the latest, as they go. One that fails can ask rbbot to try, or does
# right away, as it's set.
class Widgets::DownloadVideo < Widgets::Base
  self.title = "Download video"
  self.description = "Paste a link to a tweet, a Facebook post, a YouTube video and more, to download its video into the project's files"

  ON_FAILURE = [["Offer to ask rbbot", "offer"], ["Ask rbbot right away", "ask"]]

  setting :on_failure, :string, default: "offer", label: "When a download fails", choices: ON_FAILURE,
    hint: "rbbot tries in a new chat in the project, with the model picked by default"

  validates :on_failure, inclusion: {in: ON_FAILURE.map(&:last)}

  def self.unavailable_reason(project)
    "yt-dlp isn't installed on overbee's machine" unless VideoDownloader.available?
  end

  def ask_rbbot_on_failure? = on_failure == "ask"
end
