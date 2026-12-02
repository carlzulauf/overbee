# Searching every project's attachments and chats at once (GlobalSearch):
# its own page, linked from the account menu, which lists the newest of
# each until I type, and the search box on the machines page, whose
# results (inline) come into a frame under it, and nothing while it's empty.
class SearchesController < ApplicationController
  INLINE_LIMIT = 10

  def show
    @query = params[:q].to_s.strip
    @inline = params[:inline].present?
    @results = GlobalSearch.new(@query).results
    if @query.empty? && !@inline
      @recent_attachments = GlobalSearch.recent_attachments
      @recent_chats = GlobalSearch.recent_chats
    end
    render layout: false if turbo_frame_request?
  end
end
