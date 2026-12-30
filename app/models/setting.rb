# An app-wide preference, by key, with its value as JSON. Only what's been
# set is kept, so a preference that hasn't is its default.
class Setting < ApplicationRecord
  validates :key, presence: true, uniqueness: true

  def self.get(key, default = nil)
    record = find_by(key: key.to_s)
    record ? record.value : default
  end

  def self.set(key, value)
    find_or_initialize_by(key: key.to_s).update!(value:)
  rescue ActiveRecord::RecordNotUnique
    retry
  end

  # How many agents (child chats) a chat's model can have working at once,
  # from the settings page's Context section (see Rbbot::Tools::SpawnAgent)
  AGENT_LIMITS = [1, 2, 3, 4, 6, 8].freeze
  DEFAULT_AGENT_LIMIT = 4

  def self.agent_limit
    limit = get(:agent_limit).to_i
    AGENT_LIMITS.include?(limit) ? limit : DEFAULT_AGENT_LIMIT
  end

  def self.agent_limit=(limit)
    raise ArgumentError, "unknown agent limit #{limit.inspect}" unless AGENT_LIMITS.include?(limit.to_i)
    set(:agent_limit, limit.to_i)
  end

  # How every model's scripts are linted, but for a model with its own
  # (see LlmModel#effective_lint_mode)
  def self.lint_mode = Rbbot::LintMode.pick(get(:lint_mode))

  def self.lint_mode=(mode)
    raise ArgumentError, "unknown lint mode #{mode.inspect}" unless Rbbot::LintMode.valid?(mode)
    set(:lint_mode, mode)
  end

  # The address overbee is reached at from the internet, such as
  # https://overbee.example.com, which public share links start with,
  # wherever they're made (see AttachmentShare.url_prefix); nil until set
  def self.public_url = get(:public_url).presence

  # Saves it, without a trailing slash, or forgets it when blank. Raises
  # ArgumentError unless it's an http(s) URL with a host.
  def self.public_url=(url)
    url = url.to_s.strip.chomp("/")
    if url.empty?
      where(key: "public_url").delete_all
    else
      uri = URI.parse(url)
      raise ArgumentError, "isn't an http or https URL" unless uri.is_a?(URI::HTTP) && uri.host.present?
      set(:public_url, url)
    end
  rescue URI::InvalidURIError
    raise ArgumentError, "isn't a URL"
  end
end
