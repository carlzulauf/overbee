# One of a model server's models. Named so as not to clash with RubyLLM's
# Model, or the Model its Rails generator makes. Only enabled models that the
# server still has go in the chat's model picker.
#
# An OpenRouter model is one configured from its catalog, with providers
# pinned to it, or none for any, and maybe only endpoints that keep no data.
# The same model can be configured more than once, with different ones.
#
# Its slug, which the rbbot CLI picks it by, is made from its id when it's
# created, and kept if the server renames it (see Slug). One model at most
# is the default, which a new chat starts on, and one the summarizer, which
# writes chats' titles (see ChatTitle). The Models page picks both.
class LlmModel < ApplicationRecord
  # What a client needs to talk to the model: an OpenAI-compatible base URL,
  # its key if any, the model's id there, and options for the request's body
  # (OpenRouter's provider routing)
  Endpoint = Data.define(:base_url, :api_key, :model_id, :kind, :provider_options)

  # A chat's compacted before it's sent more than this, by default, at most
  AUTO_COMPACT_CAP = 400_000
  # ...or this share of the context length
  AUTO_COMPACT_SHARE = 0.8
  # What's kept free beyond it, at most: the summary prompt and its answer,
  # and what a round of tool calls adds before it's checked
  COMPACTION_RESERVE = 32_000
  # Characters a token, to estimate what's not been counted. Dense text
  # measured about 2.8 on OpenRouter.
  CHARS_PER_TOKEN = 3

  # Characters as tokens, by CHARS_PER_TOKEN
  def self.estimate_tokens(characters)
    (characters.to_f / CHARS_PER_TOKEN).ceil
  end

  belongs_to :model_server
  # A chat keeps its model's name, and needs another picked to go on
  has_many :chats, dependent: :nullify

  # in one order, so the same providers are the same configuration
  normalizes :providers, with: ->(slugs) { Array(slugs).compact_blank.uniq.sort }

  validates :model_id, presence: true
  validates :slug, presence: true, uniqueness: true, length: {maximum: Slug::MAX_LENGTH},
    format: {with: Slug::FORMAT, message: "uses lowercase letters, digits, . and -"}
  validate :configured_once
  validates :context_length_override, numericality: {only_integer: true, greater_than: 0, allow_nil: true}
  validates :auto_compact_at, numericality: {only_integer: true, greater_than: 0, allow_nil: true}
  validate :auto_compact_at_within_length
  validates :lint_mode, inclusion: {in: Rbbot::LintMode::ALL}, allow_nil: true

  normalizes :lint_mode, with: ->(mode) { mode.presence }

  before_validation :assign_slug, on: :create
  before_save :undefault_others, if: -> { default_model? && default_model_changed? }
  before_save :unsummarize_others, if: -> { summarizer_model? && summarizer_model_changed? }

  scope :pickable, -> { where(enabled: true, missing: false).joins(:model_server).includes(:model_server).order("model_servers.name", :model_id) }

  # What a new chat starts on: the default, if it can be picked, or else
  # the last chat's model, or else the first that can be picked
  def self.default
    pickable.find_by(default_model: true) || Chat.last_model || pickable.first
  end

  # What writes chats' titles, or nil for none, when they're cut from my
  # first message. It needn't be enabled for chats, only still there.
  def self.summarizer
    where(summarizer_model: true, missing: false).includes(:model_server).first
  end

  # The models that can write titles: any still there, enabled or not,
  # as grouped_options_for_select takes them
  def self.summarizer_options
    where(missing: false).joins(:model_server).includes(:model_server).order("model_servers.name", :model_id)
      .group_by(&:model_server).map { |server, models| [server.name, models.map { [it.display_name, it.id] }] }
  end

  # The picker's choices, as { server => [models] }, servers by name
  def self.picker_groups
    pickable.group_by(&:model_server)
  end

  # The same, as grouped_options_for_select takes them, each Claude model
  # marked, since its chat picks an effort too
  def self.picker_options(groups = picker_groups)
    groups.map do |server, models|
      [server.name, models.map { |model| [model.display_name, model.id, ({data: {claude: true}} if server.claude?)].compact }]
    end
  end

  # A token count as people write it: 262144 is 256k, 200000 200k
  def self.short_tokens(count)
    if count >= 1.megabyte && (count % 1.megabyte).zero? then "#{count / 1.megabyte}M"
    elsif count >= 1_000_000 then "#{(count / 1_000_000.0).round(1).to_s.delete_suffix(".0")}M"
    elsif count >= 1000 && (count % 1024).zero? then "#{count / 1024}k"
    elsif count >= 1000 then "#{(count / 1000.0).round}k"
    else count.to_s
    end
  end

  # A price in dollars per million tokens, as OpenRouter writes them: $15,
  # $0.38, $0.0216
  def self.short_price(dollars)
    return if dollars.nil?
    return "free" if dollars.zero?
    digits = (dollars >= 1) ? 2 : [2, 2 - Math.log10(dollars).floor].max
    "$#{format("%.#{digits}f", dollars).sub(/\.?0+\z/, "")}"
  end

  # Of a catalog model's endpoints, those a configured model may be sent to:
  # those that take tools, when any do, and keep no data, if asked
  def self.usable_endpoints(catalog_model, endpoints, zero_retention: false)
    endpoints = endpoints.select(&:supports_tools) if catalog_model.supports_tools && endpoints.any?(&:supports_tools)
    zero_retention ? endpoints.select(&:zero_retention) : endpoints
  end

  def pickable?
    enabled? && !missing?
  end

  # The length set by hand, or else the one the server gave, or nil
  def effective_context_length
    context_length_override || context_length
  end

  # The length thresholds and fits are worked out from: as the chat shows
  # it, or else, for Ollama, the model's maximum, which frix's server uses
  # (a model's length is only learned if it's loaded at a refresh)
  def compaction_length
    effective_context_length || (max_context_length if model_server&.ollama?)
  end

  # The tokens its chats are compacted at, before the model's sent more (see
  # Chat#compaction_due?): set on the Models page, or else worked out from
  # its length. nil when it's off, or there's no length to work it out from.
  def auto_compact_threshold
    return unless auto_compact?
    auto_compact_at || default_auto_compact_at
  end

  # 400k for 1M, 200k for 256k, 99k for 128k, 24k for 32k
  def default_auto_compact_at
    length = compaction_length or return
    [AUTO_COMPACT_CAP, round_down([(length * AUTO_COMPACT_SHARE).floor, length - compaction_reserve(length)].min)].min
  end

  # Whether a request of this many tokens fits, with room for the answer.
  # One whose length isn't known is taken to fit.
  def fits?(tokens)
    length = compaction_length
    length.nil? || tokens <= length - compaction_reserve(length)
  end

  # What's kept free beyond a threshold, for a model of this length
  def compaction_reserve(length = compaction_length)
    [COMPACTION_RESERVE, length / 4].min
  end

  # How its scripts are linted: its own mode, set on the Models page, or
  # else every model's (Setting.lint_mode)
  def effective_lint_mode
    lint_mode || Setting.lint_mode
  end

  # Its name, then its pinned providers': "DeepSeek V3.2 · DeepInfra, Fireworks"
  def display_name
    [name.presence || model_id, *routing_names].join(" · ")
  end

  # Its id, then its pinned providers' slugs, for a chat to keep
  def label
    [model_id, providers.join(", ").presence, ("ZDR" if zero_retention?)].compact.join(" · ")
  end

  def provider_names
    providers.map { |slug| model_server.provider_names.fetch(slug, slug) }
  end

  def pinned?
    providers.any? || zero_retention?
  end

  # OpenRouter's provider routing: only the pinned providers, with no
  # fallback to others, and only endpoints that keep no data, if asked
  def provider_options
    return {} unless pinned?
    routing = providers.any? ? {only: providers, allow_fallbacks: false} : {}
    routing[:zdr] = true if zero_retention?
    {provider: routing}
  end

  # Takes its name, context length and prices from OpenRouter's catalog. A
  # pinned model's are its providers': the longest context, as OpenRouter's
  # own for a model is, since it routes a request only to endpoints it fits,
  # and the highest price. It's missing when OpenRouter, or every pinned
  # provider, no longer has it.
  def apply_catalog(catalog_model, endpoints)
    return self.missing = true unless catalog_model
    used = self.class.usable_endpoints(catalog_model, endpoints.select { |endpoint| endpoint.model_id == model_id }, zero_retention: zero_retention?)
    used = used.select { |endpoint| providers.include?(endpoint.provider_slug) } if providers.any?
    self.name = catalog_model.name
    self.supports_tools = catalog_model.supports_tools
    self.missing = pinned? && used.empty?
    source = pinned? ? used : [catalog_model]
    self.context_length = source.filter_map(&:context_length).max || context_length
    self.input_price = source.filter_map(&:input_price).max
    self.output_price = source.filter_map(&:output_price).max
  end

  # A Claude model has none: it's reached through claude (see ClaudeReply)
  def endpoint
    raise ArgumentError, "#{model_id} is reached through claude, not HTTP" if model_server.claude?
    Endpoint.new(base_url: model_server.base_url, api_key: model_server.api_key, model_id: model_id, kind: model_server.kind,
      provider_options: provider_options)
  end

  private

  def assign_slug
    return if slug.present?
    candidates = Slug.model_candidates(model_id, providers, zero_retention?, model_server&.name)
    self.slug = Slug.unused(*candidates) { LlmModel.where(slug: it).exists? }
  end

  # Before this is saved, as the index takes one only
  def undefault_others
    LlmModel.where(default_model: true).where.not(id: id).update_all(default_model: false, updated_at: Time.current)
  end

  def unsummarize_others
    LlmModel.where(summarizer_model: true).where.not(id: id).update_all(summarizer_model: false, updated_at: Time.current)
  end

  # A model's configured once with each set of providers. A JSON column
  # can't be compared in SQL, so they're compared here.
  def configured_once
    same = LlmModel.where(model_server_id: model_server_id, model_id: model_id, zero_retention: zero_retention).where.not(id: id)
    errors.add(:model_id, "is configured with those providers already") if same.any? { |model| model.providers == providers }
  end

  def routing_names
    [provider_names.join(", ").presence, ("ZDR" if zero_retention?)].compact
  end

  def auto_compact_at_within_length
    length = compaction_length
    return unless auto_compact_at.is_a?(Integer) && length && auto_compact_at >= length
    errors.add(:auto_compact_at, "has to be less than the context length, #{self.class.short_tokens(length)}")
  end

  # To 10k at 100k and over, and to 1k below
  def round_down(tokens)
    step = (tokens >= 100_000) ? 10_000 : 1_000
    tokens / step * step
  end
end
