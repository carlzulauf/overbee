# A chat's events as JSON, for the rbbot CLI, subscribed to by the chat's
# slug: each message whole as it's created and as it streams, the chat's
# status, and a running script's output (see ChatPayload). The page gets
# the same as Turbo Streams of rendered HTML instead.
class ChatChannel < ApplicationCable::Channel
  def subscribed
    chat = Chat.find_by(slug: params[:slug].to_s) or return reject
    stream_for chat
  end
end
