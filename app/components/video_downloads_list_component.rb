# A project's latest video downloads (see VideoDownload), in its Download
# video widget: each one's link, and how it's going, its progress, the
# files it made, or why it failed, with a button to ask rbbot to try, or
# a link to the chat that is. It's replaced whole as one changes.
class VideoDownloadsListComponent < ApplicationComponent
  def self.target(project) = dom_id(project, :video_downloads)

  attr_reader :project

  def initialize(project:)
    @project = project
  end

  def host = project.host

  def downloads = @downloads ||= project.video_downloads.recent.includes(:chat).to_a

  def upload_path(upload) = host_project_upload_path(host, project, upload)

  def download_path(download) = host_project_video_download_path(host, project, download)

  def ask_rbbot_path(download) = ask_rbbot_host_project_video_download_path(host, project, download)

  def chat_path(chat) = host_project_chat_path(host, project, chat)

  # How far it's got, as a number for the progress bar, or nil for one
  # that's going without saying
  def percent(download) = download.progress.to_s[/\d+/]&.to_i
end
