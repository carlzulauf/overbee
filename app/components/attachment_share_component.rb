# What an upload's Share popover holds (AttachmentActionsComponent). On
# a project's own page, a form: Share publicly, which shares it or stops as
# it's toggled, and the link, overbee's address and /s/ then the slug, a
# random one to start, which can be changed and saved; Copy copies the link
# as it's saved. Until it's shared, all but the toggle is disabled. On the
# shared page itself (read_only), just the link, selected as the popover
# opens so it can be copied right away, and Copy.
# (attachment_share_controller.js does the toggling, Save's showing and the
# selecting.) Its ids are the upload's, as the Files widget has a popover
# for each of its files.
class AttachmentShareComponent < ApplicationComponent
  def self.popover_id(upload) = "attachment-share-#{upload.id}"

  # The frame the Files widget's popover loads this into (AttachmentSharesController#show)
  def self.frame_id(upload) = "attachment_share_frame_#{upload.id}"

  def self.form_id(upload) = "attachment_share_#{upload.id}"

  # The link's start: the public URL set in Settings, or the address the
  # page is being seen at (AttachmentShare.url_prefix)
  def self.url_prefix(request) = AttachmentShare.url_prefix(request)

  def initialize(share:, url_prefix:, read_only: false)
    @share, @url_prefix, @read_only = share, url_prefix, read_only
  end

  def form_id = self.class.form_id(@share.attachment)

  # The slug as it's saved, which the link has until a new one's saved
  def saved_slug = @share.persisted? ? @share.slug_in_database : @share.slug

  def url = "#{@url_prefix}#{saved_slug}"

  def shared? = @share.persisted? && @share.public_in_database

  def path
    attachment = @share.attachment
    host_project_attachment_share_path(attachment.record.host, attachment.record, attachment)
  end

  def error = @share.errors[:slug].first&.then { "The slug #{it}" }

  def copied
    tag.template(icon(:check, class: "size-4 shrink-0") + tag.span("Copied"), data: {clipboard_target: "copied"})
  end

  def copy_button
    tag.button(icon(:document_duplicate, class: "size-4 shrink-0") + tag.span("Copy"), type: "button",
      class: "btn btn-sm btn-primary col-start-2 row-start-1", data: {clipboard_target: "button", action: "clipboard#copy"})
  end
end
