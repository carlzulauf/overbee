require "net/http"

# A message to one of this overbee's chats, sent through its server, which
# starts the model's reply as one of mine does (Api::ChatWakesController).
# bin/deploy_from_chat has `bin/rails chat:wake` send one, over SSH, on
# overbee's machine, once a deploy it ran from the chat is done: the model
# ended its turn so overbee could restart under it, and this wakes it.
#
# The chat's given by its id and its overbee's instance (Rbbot::Resident.
# instance), as the chat's scripts have them in OVERBEE_CHAT_ID and
# OVERBEE_INSTANCE: development's chat 12 isn't production's. It's sent with
# a token for that chat, made here, as only this overbee can make one, and
# good for minutes.
#
# It can't go into the database from here: the reply runs in the server's
# job threads (Active Job's async adapter), which this process hasn't.
#
#   ChatWake.new(instance: "0a1b2c3d4e5f", chat_id: 12, content: "Deployed").deliver!
class ChatWake
  class Error < StandardError; end

  URL = "http://localhost:3336/api/chat_wakes"
  # How long the server has to come up, should it be on its way
  WAIT = 90
  # How long between tries
  INTERVAL = 3

  def initialize(instance:, chat_id:, content:, url: ENV.fetch("OVERBEE_WAKE_URL", URL), wait: WAIT)
    @instance, @chat_id, @content, @url, @wait = instance.to_s, chat_id, content.to_s, URI(url), wait
  end

  # The chat, once it's checked that it's this overbee's
  def chat
    unless @instance == Rbbot::Resident.instance
      raise Error, "That chat is another overbee's (instance #{@instance.inspect}), not this one's (#{Rbbot::Resident.instance})."
    end
    Chat.find_by(id: @chat_id) or raise Error, "There's no chat #{@chat_id} here."
  end

  # Sends the message, trying again while the server isn't answering, for
  # up to WAIT seconds. Returns the server's answer, as JSON.
  def deliver!
    raise Error, "There's nothing to send." if @content.strip.empty?
    body = JSON.generate(token: chat.generate_token_for(:wake), content: @content)
    deadline = monotonic + @wait
    begin
      response = Net::HTTP.post(@url, body, "Content-Type" => "application/json", "Accept" => "application/json")
      raise Error, "#{@url} answered #{response.code}: #{response.body.to_s.truncate(500)}" unless response.is_a?(Net::HTTPSuccess)
      JSON.parse(response.body)
    rescue SystemCallError, Net::OpenTimeout, Net::ReadTimeout, EOFError => e
      raise Error, "#{@url} didn't answer for #{@wait} seconds (#{e.class}: #{e.message})" if monotonic > deadline
      sleep INTERVAL
      retry
    end
  end

  private

  def monotonic = Process.clock_gettime(Process::CLOCK_MONOTONIC)
end
