# The files uploaded to a project, on its landing page: dropped there, listed
# ten at a time, newest first, and viewed, downloaded or deleted. They're
# served here, behind sign-in, rather than by Active Storage's public routes.
class UploadsController < ApplicationController
  PER_PAGE = 10
  # What a project's own files are served with, here and by a Show file
  # widget (ProjectWidgetsController#file). Sandboxed without
  # allow-same-origin: an SVG's or a page's own script runs, in an opaque
  # origin that can't reach overbee's cookies or pages, and fetches nothing
  # from elsewhere.
  SANDBOX = {
    "Content-Security-Policy" => "default-src 'none'; img-src 'self' data:; media-src 'self'; style-src 'unsafe-inline'; script-src 'unsafe-inline'; sandbox allow-scripts",
    "X-Content-Type-Options" => "nosniff"
  }
  # What a browser may show in place: anything else, HTML among them,
  # downloads instead. An SVG opened by itself can run its own script, but
  # #serve's sandbox keeps that in an origin of its own, away from overbee.
  INLINE = %r{\A(image/(png|jpeg|gif|webp|avif|bmp|svg\+xml)|video/.+|audio/.+|application/pdf|text/plain)\z}

  before_action :find_project
  before_action :find_upload, only: [:show, :download, :destroy]

  # A page of uploads, newest first, and whether there are more after it
  def self.page(project, offset)
    return [[], false] unless project.persisted?
    uploads = project.uploads.includes(:blob).order(created_at: :desc, id: :desc).offset(offset).limit(PER_PAGE + 1).to_a
    [uploads.first(PER_PAGE), uploads.size > PER_PAGE]
  end

  # The next page, which takes the place of the Load more frame
  def index
    @offset = params[:offset].to_i.clamp(0..)
    @uploads = self.class.page(@project, @offset)
    render layout: false
  end

  def create
    files = Array(params[:files]).select { |file| file.respond_to?(:original_filename) }
    return head(:unprocessable_content) if files.empty?
    @project.touch_access!
    blobs = files.map { ActiveStorage::Blob.create_and_upload!(io: it, filename: it.original_filename, content_type: it.content_type) }
    @project.uploads.attach(blobs)
    log_activity("upload", host: @host.name, project: @project.key, files: files.size)
    # The chat's composer puts the line saying each is attached in my message
    if request.format.json?
      uploads = @project.uploads.includes(:blob).where(blob_id: blobs.map(&:id)).order(:id)
      return render(json: {attachments: uploads.map { {id: it.id, line: Attachments.attached_line(it)} }})
    end
    # The drop area's fetch reloads the list itself
    return head(:no_content) if request.xhr?
    redirect_to host_project_path(@host, @project), status: :see_other
  end

  def show
    inline = @upload.content_type.to_s.match?(INLINE)
    serve(inline ? "inline" : "attachment")
  end

  def download
    serve("attachment")
  end

  def destroy
    @upload.purge
    redirect_to host_project_path(@host, @project), status: :see_other
  end

  private

  def serve(disposition)
    response.headers.merge!(SANDBOX)
    send_file ActiveStorage::Blob.service.path_for(@upload.blob.key),
      filename: @upload.filename.to_s, type: @upload.content_type.presence || "application/octet-stream", disposition:
  end

  def find_project
    @host = Host.enabled.find_by(name: params[:host_name]) or return head(:not_found)
    # Uploading saves the project, as opening it does; the rest need its record
    @project = if action_name == "create"
      HostProjects.for(@host).find(params[:key])
    else
      @host.projects.find_by(key: params[:key])
    end
    head(:not_found) unless @project
  end

  def find_upload
    @upload = @project.uploads.find_by(id: params[:id]) or head(:not_found)
  end
end
