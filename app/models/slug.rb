# Slugs for chats and models, which the rbbot CLI takes in a shell: short,
# unique, and only lowercase ASCII letters, digits, "." and "-" (see
# doc/completed/rbbot-cli.md).
#
# A chat's comes from its title's first words, up to WORDS of them or
# LENGTH characters: "Lint the pipeline's errors" is lint-the-pipelines-errors. A
# model's comes from its id, after its last "/", with its pinned providers
# and zdr after it: deepseek/deepseek-v4.1-flash pinned to DeepInfra is
# deepseek-v4.1-flash-deepinfra. Pinned to many, it's cut to MAX_LENGTH, at
# a "-" where it can be, keeping zdr at the end.
module Slug
  FORMAT = /\A[a-z0-9][a-z0-9.-]*\z/
  MAX_LENGTH = 80
  WORDS = 6
  LENGTH = 40

  # A chat's, or nil for a title with no letters or digits in it
  def self.from_title(title)
    words = ActiveSupport::Inflector.transliterate(title.to_s).downcase.split.map { it.gsub(/[^a-z0-9]/, "") }.reject(&:empty?)
    return if words.empty?
    words.drop(1).first(WORDS - 1).reduce(words.first.first(LENGTH)) do |slug, word|
      break slug if slug.size + 1 + word.size > LENGTH
      "#{slug}-#{word}"
    end
  end

  # A model's, then with its server's name, should that be taken
  def self.model_candidates(model_id, providers, zero_retention, server_name)
    tail = zero_retention ? "-zdr" : ""
    base = [clean(model_id.to_s.split("/").last).presence || "model", *Array(providers).map { clean(it) }].compact_blank.join("-")
    server = fit(clean(server_name), MAX_LENGTH / 4)
    [fit(base, MAX_LENGTH - tail.size) + tail,
      ("#{fit(base, MAX_LENGTH - tail.size - server.size - 1)}#{tail}-#{server}" if server.present?)].compact
  end

  # Cut to length, at its last "-" if that keeps at least half of it
  def self.fit(text, length = MAX_LENGTH)
    return text if text.size <= length
    cut = text.first(length + 1)
    boundary = cut.rindex("-")
    cut = (boundary && boundary >= length / 2) ? cut.first(boundary) : cut.first(length)
    cut.gsub(/[-.]+\z/, "")
  end

  # Lowercased, with anything else made "-", and runs of "-" squeezed
  def self.clean(text)
    text.to_s.downcase.gsub(/[^a-z0-9.-]+/, "-").squeeze("-").gsub(/\A[-.]+|[-.]+\z/, "").first(MAX_LENGTH)
  end

  # The first candidate that isn't taken, or else the last numbered from 2,
  # cut to make room for the number
  def self.unused(*candidates, &taken)
    candidates.each { |candidate| return candidate unless taken.call(candidate) }
    (2..).each do |number|
      candidate = "#{fit(candidates.last, MAX_LENGTH - number.to_s.size - 1)}-#{number}"
      return candidate unless taken.call(candidate)
    end
  end
end
