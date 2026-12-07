# A project's Download video widget's downloads (see VideoDownload): one
# started from a link pasted into it, taken off its list (its attachments
# stay), and a failed one given to rbbot, in a new chat. Each goes back to
# the widget on the project's page, which the downloads' broadcasts keep
# up to date from then on.
class VideoDownloadsController < ApplicationController
  before_action :find_project
  before_action :find_download, except: :create

  def create
    return redirect_to(page, alert: VideoDownloader::COMMAND + " isn't installed on overbee's machine", status: :see_other) unless VideoDownloader.available?
    download = VideoDownload.start(@project, params[:url])
    if download.persisted?
      log_activity("video_download", host: @host.name, project: @project.key, site: download.site)
      redirect_to page, status: :see_other
    else
      redirect_to page, alert: "Couldn't download it: #{download.errors.full_messages.to_sentence}", status: :see_other
    end
  end

  def destroy
    @download.destroy
    redirect_to page, status: :see_other
  end

  def ask_rbbot
    return redirect_to(page, alert: "It hasn't failed", status: :see_other) unless @download.failed?
    return redirect_to(host_project_chat_path(@host, @project, @download.chat), status: :see_other) if @download.chat
    chat = @download.ask_rbbot!(auto_run: current_user.auto_run?)
    redirect_to host_project_chat_path(@host, @project, chat), status: :see_other
  rescue ArgumentError => e
    redirect_to page, alert: e.message, status: :see_other
  end

  private

  # Back at the widget
  def page
    record = @project.widgets.find_by(kind: Widgets::DownloadVideo.kind)
    host_project_path(@host, @project, anchor: (helpers.dom_id(record) if record))
  end

  def find_project
    @host = Host.enabled.find_by(name: params[:host_name]) or return head(:not_found)
    @project = @host.projects.find_by(key: params[:key]) or head(:not_found)
  end

  def find_download
    @download = @project.video_downloads.find_by(id: params[:id]) or head(:not_found)
  end
end
