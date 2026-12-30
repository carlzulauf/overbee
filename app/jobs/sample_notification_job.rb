# A sample notification, a moment after it's asked for, so there's time to
# look away from the page, as I would be when a chat's done (see
# ChatNotification.deliver_sample)
class SampleNotificationJob < ApplicationJob
  def perform(url)
    ChatNotification.deliver_sample(url)
  end
end
