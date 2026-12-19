# A chat sent from one overbee to another, on another machine (see
# ChatDestination): its messages, their tool calls, and the scripts those
# ran, as JSON, which the other overbee takes in as a new chat of its own.
#
# The chat lands in the same project on the receiving machine, this one to
# the overbee that takes it in: the project whose directory it is, its path
# under the home directory carried over, as ~/projects/overbee is the same
# project on frix and nax. Its model is the one with the same slug, or
# model id, there, and else that overbee's default. A Claude session isn't
# carried over, as it's kept on the machine that had it: the next Claude
# reply starts a new one, given the chat's history (see ClaudeHistory).
#
# The sender proves it can reach the machine as me by reading TOKEN_PATH
# there over SSH, which the receiving overbee checks the request's bearer
# token against (see Api::ChatImportsController).
class ChatTransfer
  VERSION = 1
  TOKEN_PATH = ".local/state/overbee/transfer-token"

  class Error < StandardError; end

  # Made and read on a host as sh -c, so an SSH host's needs only a shell
  TOKEN_SCRIPT = <<~SH.squish
    f="$HOME/#{TOKEN_PATH}";
    [ -s "$f" ] || { mkdir -p "$(dirname "$f")" && (umask 077; od -An -N32 -tx1 /dev/urandom | tr -d ' \\n' > "$f"); };
    cat "$f"
  SH

  CHAT_ATTRIBUTES = %w[title title_custom slug slug_custom status error auto_run effort activated_skills environment last_message_at archived_at created_at llm_model_name]
  # A message's claude_uuid is its Claude session's, which isn't carried over
  SKIPPED = %w[id chat_id message_id tool_call_id ruby_process_id claude_uuid]

  # This machine's transfer token, made if there's none
  def self.token
    path = File.join(Dir.home, TOKEN_PATH)
    unless File.size?(path)
      FileUtils.mkdir_p(File.dirname(path))
      File.write(path, SecureRandom.hex(32), perm: 0o600)
    end
    File.read(path).strip
  end

  def self.valid_token?(given)
    given.present? && ActiveSupport::SecurityUtils.secure_compare(given.to_s, token)
  end

  # The chat as a Hash, for to_json
  def self.export(chat)
    raise Error, "Wait until the reply's done to send this chat." if chat.busy?
    project = chat.project
    {
      version: VERSION,
      project: {key: project.key, directory: home_relative(project.directory, project.host.home)},
      chat: chat.attributes.slice(*CHAT_ATTRIBUTES).merge(
        "model_slug" => chat.llm_model&.slug, "model_id" => chat.llm_model&.model_id
      ),
      messages: chat.messages.includes(:tool_calls).map do |message|
        attributes(message).merge("tool_calls" => message.tool_calls.map { attributes(it).merge("id" => it.id) })
      end,
      scripts: chat.scripts.map { attributes(it).merge("tool_call_id" => it.tool_call_id) }
    }
  end

  # A directory under home as ~/..., which another machine's home stands for
  def self.home_relative(directory, home)
    return directory unless home.present?
    home = home.chomp("/")
    if directory == home then "~"
    elsif directory.start_with?("#{home}/") then "~/#{directory.delete_prefix("#{home}/")}"
    else directory
    end
  end

  def self.attributes(record)
    record.attributes.except(*SKIPPED)
  end

  # Takes in an exported chat, as a new chat in project, or else in this
  # machine's project of its directory, and returns it
  def self.import!(payload, project: nil, host: project&.host || local_host)
    raise Error, "That isn't an exported chat." unless payload.is_a?(Hash)
    new(payload.deep_stringify_keys, host, project).import!
  end

  # What an exported chat's file is called
  def self.filename(chat)
    "#{chat.slug || "chat-#{chat.id}"}.overbee-chat.json"
  end

  # What the sender's told of the chat it sent
  def self.receipt(chat)
    project = chat.project
    Rails.logger.info "[overbee] chat received host=#{project.host.name} project=#{project.key} chat=#{chat.id} slug=#{chat.slug}"
    url = Rails.application.routes.url_helpers.host_project_chat_url(project.host, project, chat, host: OVERBEE[:urls].first)
    {chat: {id: chat.id, slug: chat.slug, title: chat.title, machine: project.host.name, project: project.key,
            environment: Rails.env, url: url}}
  end

  # This machine, as overbee knows it
  def self.local_host
    Host.ensure_this_machine!
    Host.for_cli(Socket.gethostname) || Host.enabled.detect(&:local?) or
      raise Error, "This overbee doesn't know its own machine (#{Socket.gethostname})."
  end

  def initialize(payload, host, project = nil)
    @payload = payload
    @host = host
    version = payload["version"]
    raise Error, "This overbee takes chats of version #{VERSION}, not #{version.inspect}. Update it." unless version == VERSION
    @project = project&.tap(&:touch_access!)
  end

  def import!
    Chat.transaction do
      raise Error, "That isn't an exported chat." unless @payload["chat"].is_a?(Hash)
      chat = project.chats.create!(chat_attributes)
      calls = import_messages(chat)
      import_scripts(chat, calls)
      chat
    end
  end

  private

  def project
    @project ||= begin
      directory = @host.expand_path(@payload.dig("project", "directory").to_s.sub(%r{\A~\z}, "~/"))
      raise Error, "The chat's project has no directory." if directory.blank?
      HostProjects.for(@host).for_directory(directory).tap(&:touch_access!)
    end
  end

  def chat_attributes
    source = @payload.fetch("chat")
    attributes = source.slice(*CHAT_ATTRIBUTES)
    attributes["status"] = "idle" if Chat::STATUSES.exclude?(attributes["status"]) || attributes["status"].in?(%w[generating waiting])
    attributes["effort"] = Chat.new.effort unless attributes["effort"].in?(ClaudeCli::EFFORTS)
    attributes["slug"] = unused_slug(attributes["slug"])
    attributes.merge("llm_model" => model(source))
  end

  # Its slug, or one like it if this overbee has a chat by it already
  def unused_slug(slug)
    return if slug.blank?
    Slug.unused(slug) { Chat.slug_taken?(it) }
  end

  def model(source)
    LlmModel.pickable.find_by(slug: source["model_slug"].to_s) ||
      LlmModel.pickable.find_by(model_id: source["model_id"].to_s) ||
      LlmModel.default
  end

  # Each message, and its tool calls, which come back as the sender's ids
  # to the new ones, for the scripts
  def import_messages(chat)
    @payload.fetch("messages", []).each_with_object({}) do |source, calls|
      message = chat.messages.create!(source.except("tool_calls", *SKIPPED))
      source.fetch("tool_calls", []).each do |call|
        calls[call["id"]] = message.tool_calls.create!(call.except(*SKIPPED)).id
      end
    end
  end

  def import_scripts(chat, calls)
    @payload.fetch("scripts", []).each do |source|
      Script.create!(source.except(*SKIPPED).merge("chat_id" => chat.id, "tool_call_id" => calls[source["tool_call_id"]]))
    end
  end
end
