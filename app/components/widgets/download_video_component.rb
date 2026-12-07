# A box to paste a link into, which downloads its video into the project's
# files (see VideoDownload), and the latest downloads, kept up to date as
# they go by their broadcasts
class Widgets::DownloadVideoComponent < Widgets::BaseComponent
  def create_path = host_project_video_downloads_path(host, project)

  def input_id = dom_id(widget.record, :url)
end
