# How every model's scripts are linted (see Setting.lint_mode), from the
# settings page's Context section. A model's own mode, set on the Models
# page, overrides it.
class LintModesController < ApplicationController
  def update
    mode = params[:id].to_s
    return head :unprocessable_content unless Rbbot::LintMode.valid?(mode)
    Setting.lint_mode = mode
    log_activity("set lint mode", mode:)
    redirect_to settings_path(anchor: "linting"), status: :see_other
  end
end
