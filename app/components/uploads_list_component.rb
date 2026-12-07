# A project's Files widget's list: the first page of its uploads, newest
# first, or that there are none. It's replaced whole, by ProjectUploads,
# as one's added or deleted, from wherever.
class UploadsListComponent < ApplicationComponent
  def self.target(project) = dom_id(project, :uploads)

  attr_reader :project

  # compact, for a Files widget a column wide (UploadComponent)
  def initialize(project:, compact: false)
    @project, @compact = project, compact
  end

  def page = @page ||= UploadsController.page(project, 0)
end
