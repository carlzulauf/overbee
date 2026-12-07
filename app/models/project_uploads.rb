# Adds files to a project's uploads, and deletes them, for everything that
# does: its page's drop area, the CLI's /attach, rbbot's upload_attachment
# and its Download video widget. Each change then updates the project's
# Files widget, whose list is broadcast whole (UploadsListComponent), as
# the widget's width has it. (Attachments is how they're found and shown.)
#
#   uploads = ProjectUploads.new(project)
#   upload = uploads.add_one(io: file, filename: "chart.png", content_type: "image/png")
#   uploads.add([{io: a, filename: "a.mp4"}, {io: b, filename: "b.mp4"}])
#   uploads.delete(upload)
class ProjectUploads
  attr_reader :project

  def initialize(project)
    @project = project
  end

  # The uploads made of the files, in order: each an io and its filename,
  # and as ActiveStorage::Blob.create_and_upload! takes them, a
  # content_type, metadata, and identify: false to keep the type given
  def add(files)
    blobs = files.map { ActiveStorage::Blob.create_and_upload!(**it) }
    project.uploads.attach(blobs)
    broadcast
    project.uploads.includes(:blob).where(blob_id: blobs.map(&:id)).order(:id).to_a
  end

  def add_one(**file) = add([file]).first

  # The upload and its file
  def delete(upload)
    upload.purge
    broadcast
  end

  # The Files widget's list, as it is now, if the project has the widget
  def broadcast
    widget = project.widgets.find_by(kind: Widgets::Files.kind)&.widget or return
    Turbo::StreamsChannel.broadcast_replace_to [project, :uploads],
      target: UploadsListComponent.target(project), renderable: UploadsListComponent.new(project:, compact: !(widget.width > 1))
  rescue => e
    Rails.logger.warn "[overbee] couldn't broadcast uploads: #{e.class}: #{e.message}"
  end
end
