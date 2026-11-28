# A domain whose images, video, audio and players the chat loads by itself,
# with its subdomains. Media from anywhere else waits for me to click it, so
# a model led astray by something it read can't send what it read to a
# server of its choosing in a URL the page fetches. Hosts without a dot (on
# the tailnet or the local network) and .local ones are trusted as well,
# without being listed (see Markdown::Trust).
#
# They're everyone's, not mine alone, since messages are rendered for
# broadcasts, where there's nobody signed in.
class TrustedMediaHost < ApplicationRecord
  # Wikipedia and its images, Giphy, Google's image search, my own sites,
  # and the players Markdown::Media embeds, which only ever get a video's or
  # tweet's id
  DEFAULTS = %w[
    wikipedia.org wikimedia.org giphy.com google.com gstatic.com mrks.io linkleaf.com
    youtube.com youtu.be youtube-nocookie.com vimeo.com twitter.com x.com
  ]
  DOMAIN = /\A(?:[a-z0-9](?:[a-z0-9-]*[a-z0-9])?\.)+[a-z][a-z0-9-]*[a-z0-9]\z/

  normalizes :domain, with: ->(domain) { normalize(domain) }

  validates :domain, presence: true, uniqueness: true,
    format: {with: DOMAIN, message: "isn't a domain, like example.com", allow_blank: true}

  # What I typed, a URL or *.example.com included, as its domain
  def self.normalize(input)
    domain = input.to_s.strip.downcase
    domain = domain.sub(%r{\A[a-z][a-z0-9+.-]*://}, "").sub(%r{[/?#].*\z}m, "").sub(/:\d*\z/, "")
    domain.sub(/\A\*?\./, "").delete_suffix(".")
  end

  # The trusted domains, as Markdown.to_html takes them
  def self.trust = Markdown::Trust.new(domains: order(:domain).pluck(:domain))

  def self.add_defaults
    insert_all(DEFAULTS.map { {domain: it} }, unique_by: :domain)
  end
end
