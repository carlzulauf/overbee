# Downloads a VideoDownload's video with yt-dlp (VideoDownloader), in a
# directory of its own, and attaches what it downloaded to the project,
# as a file dropped on its page is. Its progress is saved now and then,
# for the widget. One that fails says why, and asks rbbot to try, if the
# project's Download video widget is set to.
class VideoDownloadJob < ApplicationJob
  # How often the progress is saved, and broadcast, at most
  PROGRESS_INTERVAL = 1.second

  def perform(download_id)
    download = VideoDownload.find_by(id: download_id) or return
    return unless download.status == "queued"
    download.update!(status: "downloading")
    Dir.mktmpdir("overbee-video-") do |dir|
      files = VideoDownloader.new(download.url).download(dir) { |_line, percent| progress(download, percent) }
      download.update!(status: "done", progress: nil, error: nil, upload_ids: attach(download, files))
    end
  rescue VideoDownloader::Error => e
    failed(download, e.message)
  rescue => e
    Rails.logger.error "[overbee] video download #{download_id}: #{e.class}: #{e.message}"
    failed(download, "#{e.class}: #{e.message}") if download
  end

  private

  def progress(download, percent)
    return unless percent
    now = Time.current
    return if @saved_at && now - @saved_at < PROGRESS_INTERVAL && percent < 100
    @saved_at = now
    download.update!(progress: "#{percent.round}%")
  end

  # The ids of the attachments made of the files
  def attach(download, files)
    blobs = files.map do |path|
      File.open(path) do |io|
        ActiveStorage::Blob.create_and_upload!(io:, filename: File.basename(path),
          metadata: {"source" => "video_download", "url" => download.url})
      end
    end
    download.project.uploads.attach(blobs)
    download.project.uploads.where(blob_id: blobs.map(&:id)).order(:id).pluck(:id)
  end

  def failed(download, message)
    download.update!(status: "failed", progress: nil, error: message.truncate(4000))
    widget = download.project.widgets.find_by(kind: Widgets::DownloadVideo.kind)&.widget
    download.ask_rbbot! if widget&.ask_rbbot_on_failure?
  rescue => e
    Rails.logger.error "[overbee] video download #{download.id} couldn't fail: #{e.class}: #{e.message}"
  end
end
