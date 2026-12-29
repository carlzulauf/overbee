require "shellwords"

# A server of models with an OpenAI-compatible API: a local or tailnet Ollama,
# DwarfStar, OpenRouter. Its models are listed from the server, and start off
# disabled, until picked for chats on the Models page. Its kind decides how
# context lengths are found.
#
# OpenRouter is different. Its catalog, of hundreds of models from dozens of
# providers, is kept apart (catalog_providers, catalog_models and
# catalog_endpoints), fetched in a ModelCatalogJob, and its llm_models are only
# the ones configured: a model with, optionally, providers pinned to it.
#
# A Claude server is a subscription, reached through Claude Code's claude
# rather than over HTTP: a config directory that `claude auth login` has
# signed in, with no URL or key. Its models are ClaudeCli::MODELS, its
# account is what `claude auth status` last said, and its usage limits what
# its replies' rate_limit_events last said.
class ModelServer < ApplicationRecord
  KINDS = {"ollama" => "Ollama", "openai" => "OpenAI-compatible", "openrouter" => "OpenRouter", "claude" => "Claude subscription"}
  # What's kept of `claude auth status`, for the page
  ACCOUNT_KEYS = %w[loggedIn subscriptionType email orgName loginExpiresAt]
  OPENROUTER_URL = "https://openrouter.ai/api/v1"
  # A catalog refresh that's said nothing for this long was cut short, by a restart
  CATALOG_STALE = 10.minutes
  # Claude's usage windows as people know them, in the order they're shown
  USAGE_WINDOWS = {"five_hour" => "Session", "seven_day" => "Week"}
  # Past this share of a usage window, it's a warning
  USAGE_WARNING = 0.8

  # One of the usage windows a Claude server's replies last reported (see
  # ClaudeCli.usage_limits): its name, the share of it used, from 0 to 1,
  # when it resets, and its status
  UsageWindow = Data.define(:name, :used, :resets_at, :status) do
    def label = USAGE_WINDOWS.fetch(name) { name.humanize }
    def percent = (used * 100).round
    def warning? = used > USAGE_WARNING

    # In the server's own time zone, which is mine: "at 3:40 PM, in about 2
    # hours", or "on Friday at 9:00 AM, in 3 days" past today
    def resets_in_words
      return "soon" unless resets_at
      local = resets_at.localtime
      clock = local.strftime("%-l:%M %p")
      day = (local.to_date == Time.now.to_date) ? "at #{clock}" : "on #{local.strftime("%A")} at #{clock}"
      "#{day}, in #{ActionController::Base.helpers.distance_of_time_in_words(Time.current, resets_at)}"
    end
  end

  has_many :llm_models, -> { order(:missing, :model_id, :id) }, dependent: :destroy, inverse_of: :model_server
  has_many :catalog_providers, -> { order(:name) }, dependent: :delete_all
  has_many :catalog_models, -> { order(:model_id) }, dependent: :delete_all
  has_many :catalog_endpoints, dependent: :delete_all
  # Chats whose Claude session is this account's. The database forgets the
  # server for them when it's deleted.
  has_many :claude_chats, class_name: "Chat", foreign_key: :claude_model_server_id, inverse_of: :claude_model_server

  encrypts :api_key

  normalizes :name, with: ->(name) { name.strip }
  normalizes :base_url, with: ->(url) { url.strip.chomp("/") }
  normalizes :api_key, with: ->(key) { key.strip.presence }
  normalizes :kind, with: ->(kind) { kind.presence }
  # ~ is left as typed, and expanded when claude's run
  normalizes :config_dir, with: ->(dir) { dir.strip.sub(%r{(?<=.)/+\z}, "").presence }

  validates :name, presence: true, uniqueness: {case_sensitive: false}, length: {maximum: 63}
  validates :base_url, presence: true, length: {maximum: 255},
    format: {with: %r{\Ahttps?://[^\s/]+(/\S*)?\z}, message: "is an http:// or https:// URL"}, unless: :claude?
  validates :config_dir, presence: true, length: {maximum: 255},
    format: {with: %r{\A(?:/.*|~/.*|~)\z}, message: "is a path from / or ~", allow_blank: true}, if: :claude?
  validates :kind, inclusion: {in: KINDS.keys}, allow_nil: true
  # A new server, or one whose URL, key or kind changed, has to answer with its models
  validate :fetch_models, if: -> { !claude? && errors.none? && (new_record? || will_save_change_to_base_url? || will_save_change_to_api_key? || will_save_change_to_kind?) }
  # A new Claude server, or one whose directory changed, has to be signed in
  validate :check_sign_in, if: -> { claude? && errors.none? && (new_record? || will_save_change_to_config_dir? || will_save_change_to_kind?) }

  after_save :sync_models, if: -> { @listings }
  after_save_commit :refresh_later, if: -> { @verified }

  scope :ordered, -> { order(:name) }

  # "OpenRouter", or "OpenRouter 2" when that's taken
  def self.unused_name(name)
    taken = where("lower(name) LIKE ?", "#{sanitize_sql_like(name.downcase)}%").pluck(:name).map(&:downcase)
    [name].chain((2..).lazy.map { |n| "#{name} #{n}" }).find { |candidate| !taken.include?(candidate.downcase) }
  end

  def kind_name
    KINDS[kind]
  end

  def openrouter?
    kind == "openrouter"
  end

  def claude?
    kind == "claude"
  end

  def ollama?
    kind == "ollama"
  end

  # Where it's reached, for people: its URL, or a Claude server's directory
  def address
    claude? ? config_dir : base_url
  end

  # Claude's account, as last asked, or nil when it never was
  def auth_status
    ClaudeCli::AuthStatus.from_json(account) if account
  end

  # Whether claude, asked, said it isn't signed in
  def signed_out?
    claude? && auth_status&.signed_in? == false
  end

  # What signs a Claude server in, run in a terminal here. The directory's
  # expanded, since fish wouldn't expand a ~ after the =.
  def login_command
    "CLAUDE_CONFIG_DIR=#{Shellwords.escape(ClaudeCli.config_path(config_dir))} claude auth login" if config_dir.present?
  end

  # The usage windows its replies last reported, the session's and the
  # week's first, or none before there are any
  def usage_windows
    windows = usage_limits.is_a?(Hash) ? usage_limits["windows"] : nil
    return [] unless windows.is_a?(Hash)
    windows.map do |name, window|
      UsageWindow.new(name: name, used: window["used"].to_f, resets_at: (Time.zone.parse(window["resets_at"]) if window["resets_at"]), status: window["status"])
    end.sort_by { |window| USAGE_WINDOWS.keys.index(window.name) || USAGE_WINDOWS.size }
  end

  # What a reply's rate_limit_event said, kept, and shown on the server's
  # page if it's open. The chat's status line shows it once the reply's done.
  def note_usage_limits(info)
    update_columns(usage_limits: ClaudeCli.usage_limits(info), usage_limits_at: Time.current)
    broadcast_replace_to self, target: ActionView::RecordIdentifier.dom_id(self, :account),
      renderable: ClaudeAccountComponent.new(server: self)
  end

  # HTTP, for every kind but Claude's, which is reached through ClaudeCli
  def client
    raise ArgumentError, "#{name} is reached through claude, not HTTP" if claude?
    if openrouter? then OpenRouterClient.new(base_url: base_url, api_key: api_key)
    else ModelServerClient.new(base_url: base_url, api_key: api_key, kind: kind)
    end
  end

  # Fetches the list again, adding new models disabled, marking gone ones
  # missing and those that came back not. Returns false, with the reason in
  # errors, when the server can't be asked. OpenRouter's catalog is fetched
  # in a job instead (see #refresh_later). A Claude server asks claude
  # whether it's still signed in, and to what.
  def refresh
    return refresh_catalog if openrouter?
    return refresh_claude if claude?
    @listings = client.models
    sync_models
    true
  rescue ModelServerClient::Error => e
    errors.add(:base, e.message)
    false
  end

  # For the server list: how many models are enabled, out of how many, with
  # missing ones left out of both
  def model_counts
    present = llm_models.reject(&:missing?)
    [present.count(&:enabled?), present.size]
  end

  # Starts fetching OpenRouter's catalog, in a ModelCatalogJob
  def refresh_later
    @verified = false
    update_columns(catalog_progress: "Starting", catalog_error: nil, updated_at: Time.current)
    broadcast_catalog_status
    ModelCatalogJob.perform_later(id)
  end

  def catalog_refreshing?
    catalog_progress.present? && updated_at > CATALOG_STALE.ago
  end

  # Fetches OpenRouter's catalog, replacing the one kept, and brings the
  # configured models up to date with it: a model OpenRouter no longer has,
  # or none of whose pinned providers still offer it, is marked missing.
  # Returns false, with the reason in errors and catalog_error, when it
  # can't be had. Says how far it's got as it goes, to the page. Anything
  # else going wrong is raised, once the page has been told, rather than
  # left saying it's fetching; the catalog kept is as it was.
  def refresh_catalog
    catalog = client.catalog { |done, total| catalog_progressed(done, total) }
    transaction do
      replace_catalog(catalog)
      sync_configured_models
      update_columns(refreshed_at: Time.current, catalog_progress: nil, updated_at: Time.current,
        catalog_error: ("Couldn't fetch the providers of #{catalog.failures.size} of #{catalog.models.size} models" if catalog.failures.any?))
    end
    broadcast_refresh_to self
    true
  rescue ModelServerClient::Error => e
    errors.add(:base, e.message)
    catalog_failed(e.message)
    false
  rescue => e
    catalog_failed("Couldn't save the catalog: #{e.message}")
    raise
  end

  # Configures OpenRouter models, enabled, each with those of providers that
  # offer it pinned (with tools, when it takes them), or none when none are
  # given. With zero_retention, only endpoints that keep no data count, and
  # requests ask for them. A model none of the providers offers, or that's
  # configured that way already, is skipped. Returns the models added.
  def add_catalog_models(model_ids, providers: [], zero_retention: false)
    providers = providers.compact_blank.uniq
    found = catalog_models.where(model_id: model_ids).index_by(&:model_id)
    endpoints = catalog_endpoints.where(model_id: model_ids).group_by(&:model_id)
    model_ids.uniq.filter_map do |model_id|
      next unless (catalog_model = found[model_id])
      usable = LlmModel.usable_endpoints(catalog_model, endpoints.fetch(model_id, []), zero_retention: zero_retention)
      pinned = (usable.map(&:provider_slug) & providers).sort
      next if providers.any? && pinned.empty?
      next if zero_retention && usable.empty?
      next if llm_models.any? { |model| model.model_id == model_id && model.providers == pinned && model.zero_retention == zero_retention }
      llm_models.build(model_id: model_id, providers: pinned, zero_retention: zero_retention, enabled: true)
        .tap { |model| model.apply_catalog(catalog_model, endpoints.fetch(model_id, [])) }
        .tap(&:save!)
    end
  end

  # The catalog, compactly, for the page to filter: the providers that offer
  # any model, and the models, each with its endpoints as [provider slug,
  # context length, input price, output price, takes tools, keeps no data]
  def catalog_data
    endpoints = catalog_endpoints.pluck(:model_id, :provider_slug, :context_length, :input_price, :output_price, :supports_tools, :zero_retention)
      .group_by(&:first)
    offering = endpoints.values.flatten(1).group_by(&:second)
    {
      providers: catalog_providers.select { |provider| offering.key?(provider.slug) }.map do |provider|
        offers = offering[provider.slug]
        {slug: provider.slug, name: provider.name, headquarters: provider.headquarters,
         models: offers.size, zero_retention: offers.count(&:last)}
      end,
      models: catalog_models.map do |model|
        {id: model.model_id, name: model.name, context_length: model.context_length, input_price: model.input_price,
         output_price: model.output_price, tools: model.supports_tools, endpoints: endpoints.fetch(model.model_id, []).map { |row| row.drop(1) }}
      end
    }
  end

  # Providers' names by slug, from the catalog
  def provider_names
    @provider_names ||= catalog_providers.pluck(:slug, :name).to_h
  end

  def reload(...)
    @provider_names = nil
    super
  end

  private

  # Signed in, its account is kept, and its models are synced when it's
  # saved. Not, and it isn't saved: the form shows how to sign in.
  def check_sign_in
    status = ClaudeCli.auth_status(config_dir)
    self.account = status.raw.slice(*ACCOUNT_KEYS)
    return errors.add(:base, not_signed_in_message) unless status.signed_in?
    @listings = ClaudeCli::MODELS
  rescue ClaudeCli::Error => e
    errors.add(:base, e.message)
  end

  # Asks again, keeping what it says even signed out, so the page shows it
  def refresh_claude
    status = ClaudeCli.auth_status(config_dir)
    update_columns(account: status.raw.slice(*ACCOUNT_KEYS), updated_at: Time.current)
    @listings = ClaudeCli::MODELS
    sync_models
    return true if status.signed_in?
    errors.add(:base, not_signed_in_message)
    false
  rescue ClaudeCli::Error => e
    errors.add(:base, e.message)
    false
  end

  def not_signed_in_message
    "Claude isn't signed in at #{config_dir}"
  end

  def fetch_models
    chosen = kind
    detect_kind
    if openrouter?
      return errors.add(:base, "OpenRouter needs an API key") if api_key.blank?
      @verified = client.verify
    else
      @listings = client.models
    end
  rescue ModelServerClient::Error => e
    # left to be detected again on another try
    self.kind = chosen
    errors.add(:base, e.message)
  end

  # With no kind chosen, it's found, and an Ollama URL typed without /v1 gets it
  def detect_kind
    self.kind ||= ModelServerClient.detect_kind(base_url)
    self.base_url = "#{base_url}/v1" if kind == "ollama" && !base_url.end_with?("/v1")
  end

  def sync_models
    listings, @listings = @listings, nil
    existing = llm_models.reload.index_by(&:model_id)
    transaction do
      listings.each do |listing|
        model = existing.delete(listing.id) || llm_models.build(model_id: listing.id)
        model.update!(
          name: listing.name, missing: false, supports_tools: listing.supports_tools,
          context_length: synced_context_length(listing, model),
          max_context_length: listing.max_context_length || model.max_context_length
        )
      end
      existing.each_value { |model| model.update!(missing: true) }
      update_column(:refreshed_at, Time.current)
    end
    llm_models.reset
  end

  # A length once learned is kept when the server stops saying, as Ollama
  # does once a model unloads. Claude's lengths are only what ClaudeCli
  # guesses, until a reply says what the plan gives, which then stays.
  def synced_context_length(listing, model)
    claude? ? model.context_length || listing.context_length : listing.context_length || model.context_length
  end

  def catalog_progressed(done, total)
    # every model would be a write and a broadcast too many
    return unless done == total || (done % 25).zero?
    update_columns(catalog_progress: "#{done} of #{total} models' providers", updated_at: Time.current)
    broadcast_catalog_status
  end

  def replace_catalog(catalog)
    [catalog_providers, catalog_models, catalog_endpoints].each(&:delete_all)
    {CatalogProvider => catalog.providers, CatalogModel => catalog.models, CatalogEndpoint => catalog.endpoints}.each do |model, rows|
      model.insert_all!(rows.map { |row| row.to_h.merge(model_server_id: id) }) if rows.any?
    end
    @provider_names = nil
  end

  def sync_configured_models
    found = catalog_models.reload.index_by(&:model_id)
    endpoints = catalog_endpoints.reload.group_by(&:model_id)
    llm_models.reload.each do |model|
      model.apply_catalog(found[model.model_id], endpoints.fetch(model.model_id, []))
      # Only what the catalog says changes, so one that's invalid otherwise,
      # such as by a slug from before slugs were cut short, mustn't stop it
      model.save!(validate: false)
    end
  end

  def catalog_failed(message)
    update_columns(catalog_progress: nil, catalog_error: message, updated_at: Time.current)
    broadcast_catalog_status
  end

  def broadcast_catalog_status
    broadcast_replace_to self, target: ActionView::RecordIdentifier.dom_id(self, :catalog_status),
      partial: "model_servers/catalog_status", locals: {server: self}
  end
end
