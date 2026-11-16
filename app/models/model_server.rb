# A server of models with an OpenAI-compatible API: a local or tailnet Ollama,
# DwarfStar, OpenRouter. Its models are listed from the server, and start off
# disabled, until picked for chats on the Models page. Its kind decides how
# context lengths are found.
class ModelServer < ApplicationRecord
  KINDS = { "ollama" => "Ollama", "openai" => "OpenAI-compatible", "openrouter" => "OpenRouter" }

  has_many :llm_models, -> { order(:missing, :model_id) }, dependent: :destroy, inverse_of: :model_server

  encrypts :api_key

  normalizes :name, with: ->(name) { name.strip }
  normalizes :base_url, with: ->(url) { url.strip.chomp("/") }
  normalizes :api_key, with: ->(key) { key.strip.presence }
  normalizes :kind, with: ->(kind) { kind.presence }

  validates :name, presence: true, uniqueness: { case_sensitive: false }, length: { maximum: 63 }
  validates :base_url, presence: true, length: { maximum: 255 },
    format: { with: %r{\Ahttps?://[^\s/]+(/\S*)?\z}, message: "is an http:// or https:// URL" }
  validates :kind, inclusion: { in: KINDS.keys }, allow_nil: true
  # A new server, or one whose URL, key or kind changed, has to answer with its models
  validate :fetch_models, if: -> { errors.none? && (new_record? || will_save_change_to_base_url? || will_save_change_to_api_key? || will_save_change_to_kind?) }

  after_save :sync_models, if: -> { @listings }

  scope :ordered, -> { order(:name) }

  def kind_name
    KINDS[kind]
  end

  def client
    ModelServerClient.new(base_url: base_url, api_key: api_key, kind: kind)
  end

  # Fetches the list again, adding new models disabled, marking gone ones
  # missing and those that came back not. Returns false, with the reason in
  # errors, when the server can't be asked.
  def refresh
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

  private

  def fetch_models
    chosen = kind
    detect_kind
    @listings = client.models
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
          # a length once learned is kept when the server stops saying, as Ollama does once a model unloads
          context_length: listing.context_length || model.context_length,
          max_context_length: listing.max_context_length || model.max_context_length,
        )
      end
      existing.each_value { |model| model.update!(missing: true) }
      update_column(:refreshed_at, Time.current)
    end
    llm_models.reset
  end
end
