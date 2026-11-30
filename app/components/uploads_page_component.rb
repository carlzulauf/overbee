# A page of a project's uploads, and a frame to load the next page into,
# which then has the frame for the one after
class UploadsPageComponent < ApplicationComponent
  def initialize(project:, uploads:, more:, offset:)
    @project, @uploads, @more, @offset = project, uploads, more, offset
  end

  def next_offset = @offset + UploadsController::PER_PAGE
end
