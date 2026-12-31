# A project's upload shared publicly: anyone with its link, /s/:slug, sees
# its page (SharedAttachmentsController) without signing in, while it's
# public. The slug starts as RANDOM_LENGTH random letters and digits, and
# can be one of my own.
#
#   share = AttachmentShare.for(upload)   # its share, or a new one, unsaved
#   share.update!(public: true)
#   AttachmentShare.shared.find_by(slug: "aB3x")
class AttachmentShare < ApplicationRecord
  CHARACTERS = [*"a".."z", *"A".."Z", *"0".."9"].freeze
  RANDOM_LENGTH = 4
  FORMAT = /\A[A-Za-z0-9_-]+\z/
  MAX_LENGTH = 64

  belongs_to :attachment, class_name: "ActiveStorage::Attachment"

  validates :slug, presence: true, length: {maximum: MAX_LENGTH}, uniqueness: {case_sensitive: true},
    format: {with: FORMAT, message: "can only have letters, digits, - and _"}

  scope :shared, -> { where(public: true) }

  def self.for(attachment)
    find_or_initialize_by(attachment:) { it.slug = random_slug }
  end

  # Where links start: Setting.public_url once it's set, so a link made
  # over the tailnet works for anyone, or else the address of the request
  # it's made in; nil with neither
  def self.base_url(request = nil) = Setting.public_url || request&.base_url

  def self.url_prefix(request = nil) = base_url(request)&.then { "#{it}/s/" }

  # Its page, and its file itself, served as it is, which an <img> or a
  # GitHub PR can show (nil without a base_url)
  def url(request = nil) = self.class.url_prefix(request)&.then { "#{it}#{slug}" }

  def file_url(request = nil) = url(request)&.then { "#{it}/file" }

  # RANDOM_LENGTH characters no share has yet
  def self.random_slug
    loop do
      slug = Array.new(RANDOM_LENGTH) { CHARACTERS.sample(random: SecureRandom) }.join
      return slug unless exists?(slug:)
    end
  end
end
