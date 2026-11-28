# Slugs for chats and models, which the rbbot CLI takes in a shell: short,
# unique, and only lowercase ASCII letters, digits, "." and "-" (see
# doc/rbbot-cli.md).
#
# A chat's comes from its title's first words, up to WORDS of them or
# LENGTH characters: "Lint the pipeline's errors" is lint-the-pipelines-errors. A
# model's comes from its id, after its last "/", with its pinned providers
# and zdr after it: deepseek/deepseek-v4.1-flash pinned to DeepInfra is
# deepseek-v4.1-flash-deepinfra.
module Slug
  FORMAT = /\A[a-z0-9][a-z0-9.-]*\z/
  MAX_LENGTH = 64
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
    base = [clean(model_id.to_s.split("/").last), *Array(providers).map { clean(it) }, ("zdr" if zero_retention)].compact_blank.join("-")
    base = "model" if base.empty?
    [base, ("#{base}-#{clean(server_name)}" if clean(server_name).present?)].compact
  end

  # Lowercased, with anything else made "-", and runs of "-" squeezed
  def self.clean(text)
    text.to_s.downcase.gsub(/[^a-z0-9.-]+/, "-").squeeze("-").gsub(/\A[-.]+|[-.]+\z/, "").first(MAX_LENGTH)
  end

  # The first candidate that isn't taken, or else the last numbered from 2
  def self.unused(*candidates, &taken)
    candidates.each { |candidate| return candidate unless taken.call(candidate) }
    (2..).each do |number|
      candidate = "#{candidates.last}-#{number}"
      return candidate unless taken.call(candidate)
    end
  end
end
