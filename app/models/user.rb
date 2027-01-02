# An underbee user who has signed in. Only global admins get that far.
class User < ApplicationRecord
  has_many :sessions, dependent: :destroy
  # Machines the rbbot CLI is signed in on
  has_many :cli_tokens, dependent: :delete_all
  has_many :cli_logins, dependent: :delete_all
  # Messages typed and not sent
  has_many :chat_inputs, dependent: :delete_all

  def self.sign_in!(auth)
    info = auth.extra.raw_info
    find_or_initialize_by(sub: auth.uid).tap do |user|
      user.update!(name: info["name"], email: info["email"], role: info["role"], last_signed_in_at: Time.current)
    end
  end

  def admin?
    role == "admin"
  end

  # My keyboard shortcuts, with the defaults
  def shortcuts
    Keybindings.new(keybindings)
  end

  def display_name
    name.presence || email.presence || sub
  end
end
