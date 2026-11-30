# Galleries of daisyUI's styles, each shown alongside its markup, for picking from,
# overbee's icons, and the flash's toasts, to try out
class PreviewsController < ApplicationController
  def index
  end

  def buttons
  end

  def icons
  end

  def inputs
  end

  def notifications
  end

  # Shows a sample toast, as an action's flash would: appended by a turbo
  # stream, or on the next page, after a redirect
  def notify
    kind = (params[:kind] == "alert") ? :alert : :notice
    message = "A sample #{kind}, sent at #{Time.current.strftime("%-l:%M:%S %P")}"
    respond_to do |format|
      format.turbo_stream do
        flash = FlashComponent.new(alert: (message if kind == :alert), notice: (message if kind == :notice))
        render turbo_stream: turbo_stream.append("toasts", flash)
      end
      format.html { redirect_to notifications_previews_path, kind => message }
    end
  end
end
