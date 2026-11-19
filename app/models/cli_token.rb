# A machine the rbbot CLI is signed in on, as me. The token is only ever
# given to the CLI, once (see CliLogin); what's kept is its SHA-256. It can
# do what a signed-in browser can, so it goes when I revoke it on the CLI
# sign-ins page, sign out with rbbot --logout, or underbee stops letting me
# in.
class CliToken < ApplicationRecord
  PREFIX = "rbbot_"
  # How often its last use is saved, at most
  TOUCH_INTERVAL = 1.minute

  belongs_to :user

  validates :machine, presence: true, length: { maximum: CliLogin::MACHINE_LENGTH }

  scope :recent, -> { order(Arel.sql("coalesce(last_used_at, created_at) DESC")) }

  def self.digest(token) = Digest::SHA256.hexdigest(token.to_s)

  # A new one for the user, returning [record, token]
  def self.issue!(user, machine)
    token = "#{PREFIX}#{SecureRandom.base58(32)}"
    [user.cli_tokens.create!(machine: machine, token_digest: digest(token)), token]
  end

  # The token's record, noting its use, or nil
  def self.authenticate(token)
    return if token.blank?
    find_by(token_digest: digest(token))&.tap(&:used!)
  end

  def used!
    update_column(:last_used_at, Time.current) if last_used_at.nil? || last_used_at.before?(TOUCH_INTERVAL.ago)
  end
end
