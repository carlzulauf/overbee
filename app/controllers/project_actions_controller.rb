# What clicking a project on the dashboard opens (see ProjectAction), kept in
# a long-term cookie as the theme is. The landing page is the default, so only
# the others are kept.
class ProjectActionsController < ApplicationController
  def update
    action = ProjectAction.pick(params[:id])
    if action == ProjectAction::DEFAULT
      cookies.delete(:overbee_project_action)
    else
      cookies.permanent[:overbee_project_action] = {value: action, same_site: :lax}
    end
    redirect_back fallback_location: root_url, status: :see_other
  end
end
