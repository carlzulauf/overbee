# An upload's actions, as joined icon buttons: View, which opens its page
# (AttachmentsController), if there's a view_path; Share, which opens its
# Share popover (AttachmentShareComponent); View Raw, which opens the file
# by itself in a tab, if there's a raw_path; Download; and Delete, if
# there's a delete_path. On its page the popover's content comes with it
# (share); in the Files widget's rows, a frame loads it (share_src) the
# first time the popover opens, so a list doesn't build a share for each.
class AttachmentActionsComponent < ApplicationComponent
  def initialize(upload:, download_path:, raw_path: nil, view_path: nil, delete_path: nil, share: nil, share_src: nil)
    raise ArgumentError, "give share or share_src" unless share || share_src
    @upload, @download_path, @raw_path, @view_path = upload, download_path, raw_path, view_path
    @delete_path, @share, @share_src = delete_path, share, share_src
  end

  def popover_id = AttachmentShareComponent.popover_id(@upload)

  def reference = Attachments.reference(@upload)

  def button_class = "btn btn-sm btn-square join-item"

  def delete_confirmation = "Delete #{@upload.filename}?"
end
