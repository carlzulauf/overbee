# One overbee a chat can be sent to, in its Send popover, with its Send, or
# how sending went. It's replaced as that changes, by ChatSendsController
# and ChatSendJob, which know only the row's key (ChatSendsController.row_key),
# and the destination once it's found again.
class ChatSendDestinationComponent < ApplicationComponent
  STATES = [nil, :sending, :sent, :failed].freeze

  def self.target(key) = "chat-send-#{key}"

  # state: nil, before it's sent; :sending; :sent, with what the other
  # overbee said (sent); or :failed, with why (message). label names the
  # row while there's no destination to name it.
  def initialize(chat:, key:, destination: nil, state: nil, label: nil, sent: nil, message: nil)
    @chat, @key, @destination, @label, @sent, @message = chat, key, destination, label, sent || {}, message
    @state = state&.to_sym
    raise ArgumentError, "unknown state #{state.inspect}" unless STATES.include?(@state)
  end

  def name = @destination ? @destination.host.name : @label.presence || @key

  def where
    running = @destination.running? ? "running on #{@destination.port}" : "not running, added with rails runner"
    "#{@destination.environment} · #{running}"
  end

  def sent_as = @sent["slug"] || "chat #{@sent["id"]}"

  # Where the chat is on the other overbee, if it's somewhere this browser
  # can reach: the other's own localhost isn't
  def sent_url
    url = @sent["url"].to_s
    url if url.start_with?("http") && !URI(url).host.to_s.in?(%w[localhost 127.0.0.1])
  end

  def sendable? = @destination.present? && @state != :sent && @state != :sending

  def send_button
    project = @chat.project
    button_to (@state == :failed) ? "Retry" : "Send", host_project_chat_sends_path(project.host, project, @chat),
      params: {machine: @destination.host.name, port: @destination.port, label: "#{@destination.host.name} (#{@destination.environment})"},
      class: "btn btn-neutral btn-xs"
  end
end
