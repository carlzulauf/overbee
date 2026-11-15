# Whether terminals take the theme's colors, kept in a long-term cookie. On is
# the default, so only off is kept.
class ThemeColorsController < ApplicationController
  def update
    if params[:id] == "off"
      cookies.permanent[:overbee_theme_colors] = { value: "off", same_site: :lax }
    else
      cookies.delete(:overbee_theme_colors)
    end
    redirect_back fallback_location: root_url, status: :see_other
  end
end
