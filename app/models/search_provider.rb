# A web search provider the web_search tool can use, set up in Settings, for
# every chat: SearXNG, at its URL, or Brave, with its API key. The key's
# encrypted at rest, and only its last four characters are shown again.
# Which one searches is WebSearch's to say.
class SearchProvider < ApplicationRecord
  KINDS = %w[searxng brave]
  NAMES = {"searxng" => "SearXNG", "brave" => "Brave"}

  encrypts :api_key

  normalizes :api_key, with: ->(key) { key.strip.presence }
  normalizes :base_url, with: ->(url) { url.strip.chomp("/").presence }

  validates :kind, inclusion: {in: KINDS}, uniqueness: true
  validates :base_url, presence: true, format: {with: %r{\Ahttps?://[^\s/]+(/\S*)?\z}, message: "must be an http(s) URL", allow_blank: true}, if: :searxng?
  validates :api_key, presence: true, if: :brave?
  validate :check_key, if: -> { brave? && api_key.present? && will_save_change_to_api_key? }

  def self.searxng = find_by(kind: "searxng")
  def self.brave = find_by(kind: "brave")

  def searxng? = kind == "searxng"
  def brave? = kind == "brave"
  def name = NAMES.fetch(kind)

  # The key as it's shown again: its last four characters
  def key_hint = ("…#{api_key.last(4)}" if api_key.present?)

  def client
    brave? ? WebSearch::Brave.new(api_key) : WebSearch::Searxng.new(base_url)
  end

  private

  # A key Brave turns away isn't saved. One that couldn't be checked, as
  # Brave was down or rate limited it, is.
  def check_key
    client.search("overbee", count: 1)
  rescue WebSearch::KeyRejected => e
    errors.add(:base, e.message)
  rescue WebSearch::Error
    nil
  end
end
