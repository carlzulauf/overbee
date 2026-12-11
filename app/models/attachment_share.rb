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

  # RANDOM_LENGTH characters no share has yet
  def self.random_slug
    loop do
      slug = Array.new(RANDOM_LENGTH) { CHARACTERS.sample(random: SecureRandom) }.join
      return slug unless exists?(slug:)
    end
  end
end
