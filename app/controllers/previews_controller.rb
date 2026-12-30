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
    return system_notification if params[:kind] == "system"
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

  private

  # A notification as a chat sends once it's done, in 5 seconds. Clicking it
  # opens the previews, as it isn't shown while I'm looking at what it opens.
  def system_notification
    SampleNotificationJob.set(wait: 5.seconds).perform_later(previews_path)
    respond_to do |format|
      format.turbo_stream { head :no_content }
      format.html { redirect_to notifications_previews_path }
    end
  end
end
