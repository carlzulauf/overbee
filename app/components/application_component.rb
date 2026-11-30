# What every component has, beyond ViewComponent's: Turbo's frames and
# streams, as a view has them (turbo_frame_tag, turbo_stream_from,
# turbo_stream), overbee's icons (icon, see Icons), and dom_id on the class, for the id of a component that's
# a broadcast's target, which the broadcast and the component both use:
#
#   def self.target(chat) = dom_id(chat, :status)
#
#   broadcast_replace_to chat, target: ChatStatusComponent.target(chat),
#     renderable: ChatStatusComponent.new(chat:)
#
# (see config/initializers/turbo_components.rb for broadcasting one)
class ApplicationComponent < ViewComponent::Base
  include Turbo::FramesHelper
  include Turbo::StreamsHelper
  include IconHelper
  extend ActionView::RecordIdentifier
end
