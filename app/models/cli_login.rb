# The rbbot CLI asking to be signed in, as a device flow: it's given a code
# to show me and a secret to poll with, I approve the code in the browser,
# and its next poll gets a token (CliToken), once, and the login's gone.
# Unapproved, it expires after TTL.
class CliLogin < ApplicationRecord
  TTL = 10.minutes
  # How often the CLI polls, in seconds
  INTERVAL = 2
  MACHINE_LENGTH = 63
  # Consonants, so a code never spells anything, and none that look alike
  ALPHABET = "BCDFGHJKLMNPQRSTVWXZ".chars

  belongs_to :user, optional: true

  validates :machine, presence: true, length: { maximum: MACHINE_LENGTH }

  scope :live, -> { where(expires_at: Time.current..) }

  # A new one for a machine, returning [record, secret]. Expired ones are
  # cleared out first.
  def self.start!(machine)
    where(expires_at: ...Time.current).delete_all
    secret = SecureRandom.base58(32)
    code = Array.new(8) { ALPHABET.sample(random: SecureRandom) }.join.insert(4, "-")
    [create!(machine: machine.to_s.strip.first(MACHINE_LENGTH), code: code, secret_digest: CliToken.digest(secret), expires_at: TTL.from_now), secret]
  rescue ActiveRecord::RecordNotUnique
    retry
  end

  # A live one by its code, typed in any case
  def self.find_code(code)
    live.find_by(code: code.to_s.strip.upcase)
  end

  def approved? = approved_at.present?

  def approve!(user)
    update!(user: user, approved_at: Time.current)
  end

  # What a poll with the secret gets: :pending, :expired, or a token,
  # issued once, as the login is deleted
  def self.redeem(secret)
    login = find_by(secret_digest: CliToken.digest(secret)) or return :expired
    return :expired if login.expires_at.past?
    return :pending unless login.approved?
    transaction do
      return :expired if where(id: login.id).delete_all.zero?
      CliToken.issue!(login.user, login.machine).last
    end
  end
end
