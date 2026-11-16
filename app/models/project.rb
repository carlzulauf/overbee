# A directory on a host, which the dashboard lists and rbbot's chats belong
# to. tproj names most of them, and a tmux session that matches no tproj
# project is one too, named after its session (see HostProjects).
#
# A record is kept for each project overbee has touched, which is when it was
# last accessed. The ones HostProjects builds for the rest aren't saved until
# they're accessed. Either way it carries its tmux session and tproj project,
# when it has them, which aren't saved.
class Project < ApplicationRecord
  belongs_to :host
  has_many :chats, dependent: :destroy

  attr_accessor :session, :tproj

  validates :key, presence: true, uniqueness: { scope: :host_id }
  validates :directory, presence: true

  def to_param
    key
  end

  def name = key

  # Whether it has a tmux session
  def active?
    session.present?
  end

  def launchable?
    tproj&.launchable? || false
  end

  # Whether its terminal can be opened: its session's, tproj's once launched,
  # or for a project that isn't tproj's, a new session of its name
  def terminal?
    active? || launchable? || (tproj.nil? && key.match?(Tmux::NAME))
  end

  # The session it has, or would have once it's launched
  def session_name
    session&.name || tproj&.session || key
  end

  # Opening the project page, its terminal or its editor. Saves the record
  # the first time, and keeps its directory up to date.
  def touch_access!
    update!(accessed_at: Time.current)
  end
end
