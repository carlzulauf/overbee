# An upload shared publicly (AttachmentShare), at /s/:slug, to anyone with
# the link, signed in or not: its page, as a project's own has it but with
# no nav bar or project header, and no Delete, and its file, by itself with
# raw=true. One that isn't
# shared, or no longer is, isn't found.
class SharedAttachmentsController < ApplicationController
  include ServesUploads

  skip_before_action :require_sign_in!, :recheck_if_due!
  before_action :find_share

  def show
    return serve_raw(@upload) if params[:raw] == "true"
    @view = AttachmentView.new(@upload)
  end

  def file
    serve_in_place(@upload)
  end

  def download
    serve_upload(@upload, "attachment")
  end

  private

  def find_share
    @share = AttachmentShare.shared.includes(attachment: :blob).find_by(slug: params[:slug]) or return head(:not_found)
    @upload = @share.attachment
  end
end
