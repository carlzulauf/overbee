# A page of a project's uploads, and a frame to load the next page into,
# which then has the frame for the one after
class UploadsPageComponent < ApplicationComponent
  # compact, for a Files widget a column wide (UploadComponent)
  def initialize(project:, uploads:, more:, offset:, compact: false)
    @project, @uploads, @more, @offset, @compact = project, uploads, more, offset, compact
  end

  def next_offset = @offset + UploadsController::PER_PAGE
end
