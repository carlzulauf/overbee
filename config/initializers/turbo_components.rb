# Components broadcast as partials do: give any Turbo broadcast a component
# as renderable:, from a model, a job or anywhere else,
#
#   broadcast_replace_to chat, target: ..., renderable: ChatStatusComponent.new(chat:)
#   Turbo::StreamsChannel.broadcast_append_to stream, target: ..., renderable: RowComponent.new(row:)
#
# as a controller already can (turbo_stream.replace(target, component)).
# A model's own broadcasts render a renderable without the layout, but
# Turbo::StreamsChannel's would wrap it in the application's whole page, so
# this leaves the layout out there too, unless it's asked for.
module TurboComponents
  def broadcast_action_to(*streamables, **options)
    options[:layout] = false if options.key?(:renderable) && !options.key?(:layout)
    super
  end

  def broadcast_render_to(*streamables, **options)
    options[:layout] = false if options.key?(:renderable) && !options.key?(:layout)
    super
  end

  # A component can't be put in a job's arguments, so it's rendered now
  # rather than later: say so where it's asked for, not in the job
  def broadcast_action_later_to(*streamables, **options)
    raise ArgumentError, "a renderable can't be broadcast later; render it with broadcast_#{options[:action]}_to" if options.key?(:renderable)
    super
  end
end

Rails.application.config.to_prepare do
  Turbo::StreamsChannel.singleton_class.prepend(TurboComponents) unless Turbo::StreamsChannel.singleton_class < TurboComponents
end
