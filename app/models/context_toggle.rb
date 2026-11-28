# A skill, extension or tool turned off for rbbot's chats, on the settings
# page's Context section. Only what's off is kept, by name, so a new skill,
# extension or tool is on. A skill is turned off by its name, wherever it's
# loaded from. A chat sees a change from its next reply.
class ContextToggle < ApplicationRecord
  KINDS = %w[skill extension tool]

  validates :kind, inclusion: {in: KINDS}
  validates :name, presence: true, uniqueness: {scope: :kind}

  # The names of the kind that are off
  def self.disabled(kind) = where(kind: kind.to_s).pluck(:name).to_set

  def self.enabled?(kind, name) = !where(kind: kind.to_s, name: name.to_s).exists?

  def self.set(kind, name, enabled)
    if enabled
      where(kind: kind.to_s, name: name.to_s).delete_all
    else
      find_or_create_by!(kind: kind.to_s, name: name.to_s)
    end
  rescue ActiveRecord::RecordNotUnique
    retry
  end
end
