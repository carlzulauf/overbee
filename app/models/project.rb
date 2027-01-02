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
  # Messages typed and not sent, its new chat's among them
  has_many :chat_inputs, dependent: :delete_all
  # Files dropped on its landing page
  has_many_attached :uploads
  # What its page shows (see Widgets)
  has_many :widgets, class_name: "ProjectWidget", dependent: :destroy
  # Videos downloaded from links by its Download video widget
  has_many :video_downloads, dependent: :delete_all

  # A remote's URL on GitHub, by SSH or HTTPS, and the owner/name in it
  GITHUB_REMOTE = %r{\A(?:https?://|ssh://)?(?:[^@/]+@)?github\.com[:/](?<repo>[\w.-]+/[\w.-]+?)(?:\.git)?/?\z}
  # The remote gh would pick, first, when there are more than one
  GITHUB_REMOTE_PREFERENCE = %w[upstream github origin]

  attr_accessor :session, :tproj

  validates :key, presence: true, uniqueness: {scope: :host_id}
  validates :directory, presence: true

  def to_param
    key
  end

  def name = key

  # The connectors a new chat here starts with: those its last new chat was
  # given (see Chat#connectors)
  def connectors
    ids = Array(connector_ids)
    ids.empty? ? Connector.none : Connector.where(id: ids).ordered
  end

  # What page titles and the desktop app's tabs call it: tproj's abbreviation,
  # such as ovb for overbee, when it has one
  def short_name = tproj&.launch_name || name

  # Its directory, for people, with ~ for its host's home directory
  def display_directory = host.display_path(directory)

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
  # Its checkout's branch, uncommitted changes and last commit, asked of its
  # host, or nil when its directory isn't a git checkout or can't be reached
  Git = Data.define(:branch, :changes, :commit)

  def git
    return @git if defined?(@git)
    branch = host.run("git", "-C", directory, "rev-parse", "--abbrev-ref", "HEAD")
    @git = if branch.success && branch.output.present?
      status = host.run("git", "-C", directory, "status", "--porcelain")
      commit = host.run("git", "-C", directory, "log", "-1", "--format=%h %s (%cr)")
      Git.new(branch: branch.output.strip, changes: status.output.lines.size, commit: commit.output.strip.presence)
    end
  end

  # The GitHub repository its checkout's remotes point to, as owner/name, or
  # nil when none do. It's asked of its host and kept ten minutes, unless
  # the host couldn't say, which is asked again next time.
  def github_repo
    return @github_repo if defined?(@github_repo)
    found = Rails.cache.fetch([host, directory, "github_repo"], expires_in: 10.minutes, skip_nil: true) do
      remotes = host.run("git", "-C", directory, "remote", "-v")
      self.class.github_repo_in(remotes.output).to_s if remotes.success?
    end
    @github_repo = found.presence
  end

  # The GitHub repository in `git remote -v`'s output, as owner/name, from
  # the remote gh would use
  def self.github_repo_in(remotes)
    repos = remotes.to_s.lines.filter_map do |line|
      name, url = line.split
      repo = url.to_s[GITHUB_REMOTE, :repo]
      [name, repo] if repo
    end.to_h
    GITHUB_REMOTE_PREFERENCE.filter_map { repos[it] }.first || repos.values.first
  end
end
