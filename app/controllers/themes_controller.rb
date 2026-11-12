# Light, dark, or the system's choice, kept in a long-term cookie
class ThemesController < ApplicationController
  def update
    if THEMES.key?(params[:id])
      cookies.permanent[:overbee_theme] = { value: params[:id], same_site: :lax }
    else
      cookies.delete(:overbee_theme)
    end
    redirect_back fallback_location: root_url, status: :see_other
  end
end
