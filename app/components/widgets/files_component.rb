# The files uploaded to the project, ten at a time, newest first, under
# where to drop more. A column wide, the drop area's smaller and each
# file's row is simpler (UploadComponent's compact one). The list's kept
# up to date as files are added or deleted (ProjectUploads).
class Widgets::FilesComponent < Widgets::BaseComponent
  def compact? = !wide?

  def drop_area_class
    size = compact? ? "min-h-28 gap-1 p-4" : "min-h-56 gap-3 p-8"
    "flex cursor-pointer flex-col items-center justify-center rounded-box border-2 border-dashed border-base-300 text-center transition-colors hover:border-primary/60 #{size}"
  end
end
