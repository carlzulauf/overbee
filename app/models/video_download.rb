# A video downloaded from a link, by a project's Download video widget
# (Widgets::DownloadVideo), into its attachments. It's queued, downloading
# (with its progress) by VideoDownloadJob, which runs yt-dlp
# (VideoDownloader) without a model, then done, with the attachments it
# made, or failed, with why. A failed one can ask rbbot to try, in a new
# chat in the project, by hand or as the widget's set to.
#
# Each change is broadcast to the widget, which lists the project's latest.
class VideoDownload < ApplicationRecord
  STATUSES = %w[queued downloading done failed]
  # How many the widget lists
  RECENT = 5
  # One that's been queued or downloading this long without a word was
  # lost, as when overbee restarted during it
  STALLED_AFTER = VideoDownloader::TIMEOUT + 5.minutes

  belongs_to :project
  belongs_to :chat, optional: true

  attribute :upload_ids, :json, default: -> { [] }

  validates :status, inclusion: {in: STATUSES}
  validates :url, presence: true, length: {maximum: 2048}
  validate :web_address

  scope :recent, -> { order(created_at: :desc, id: :desc).limit(RECENT) }

  after_commit :broadcast_list

  # Queues a download of the link, unless it isn't one
  def self.start(project, url)
    download = project.video_downloads.create(url: url.to_s.strip)
    VideoDownloadJob.perform_later(download.id) if download.persisted?
    download
  end

  # The attachments it made, in the project's uploads, that are still there
  def uploads = project.uploads.includes(:blob).where(id: upload_ids).order(:id)

  def done? = status == "done"

  def running? = status.in?(%w[queued downloading]) && !stalled?

  def failed? = status == "failed" || stalled?

  def stalled? = status.in?(%w[queued downloading]) && updated_at < STALLED_AFTER.ago

  def failure = stalled? ? "It stopped without finishing, perhaps when overbee restarted" : error

  # The site, as the list shows it
  def site = URI.parse(url).host.to_s.delete_prefix("www.")

  # Asks rbbot to download it in a new chat in the project, with the model
  # picked by default, and says which chat
  def ask_rbbot!(auto_run: User.order(:last_signed_in_at).last&.auto_run? || false)
    model = LlmModel.default or raise ArgumentError, "Enable a model on the Models page first"
    project.touch_access!
    new_chat = project.chats.create!(llm_model: model, auto_run:)
    new_chat.ask!(prompt)
    update!(chat: new_chat)
    new_chat
  end

  # What rbbot's asked, with what went wrong
  def prompt
    <<~PROMPT
      Download the video at #{url} and attach it to this project with the upload_attachment tool, then show it to me.

      overbee's Download video widget couldn't: it ran yt-dlp (#{VideoDownloader::COMMAND} --format "bv*+ba/b" --merge-output-format mp4 -- URL) on overbee's machine, which said:

      ```
      #{failure.to_s.truncate(2000)}
      ```

      Find another way: a newer yt-dlp (`nix run nixpkgs#yt-dlp`), different options or cookies, or the media URL in the page itself.
    PROMPT
  end

  private

  def web_address
    uri = URI.parse(url.to_s)
    errors.add(:url, "isn't a web address") unless uri.is_a?(URI::HTTP) && uri.host.present?
  rescue URI::InvalidURIError
    errors.add(:url, "isn't a web address")
  end

  def broadcast_list
    Turbo::StreamsChannel.broadcast_replace_to [project, :video_downloads],
      target: VideoDownloadsListComponent.target(project), renderable: VideoDownloadsListComponent.new(project:)
  rescue => e
    Rails.logger.warn "[overbee] couldn't broadcast video downloads: #{e.class}: #{e.message}"
  end
end
