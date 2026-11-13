# The terminal font this device uses, kept in a long-term cookie
class FontsController < ApplicationController
  def update
    font = TerminalFont.pick(params[:id])
    cookies.permanent[:overbee_font] = { value: font.id, same_site: :lax }
    redirect_back fallback_location: root_url, status: :see_other
  end
end
