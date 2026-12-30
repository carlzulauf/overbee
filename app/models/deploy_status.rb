require "open3"

# Whether this overbee is running what's on main. What's running is the
# checkout's commit as overbee started; what's on main is what GitHub's
# webhook (GithubWebhooksController) last said a push moved it to, which
# overbee fetches (DeployStatusJob). Until one's come, main is taken to be
# what's running.
#
# The settings page (DeployStatusComponent) and the account menu
# (DeployMenuComponent) show it, and each page that has the menu follows
# STREAM, so a push or a deploy shows everywhere as it happens. Deploying
# is mine to start, with their Deploy button (DeploysController), and not
# the push's, as it restarts overbee.
#
#   status = DeployStatus.current
#   status.up_to_date?  # => false
#   status.behind       # => 3
class DeployStatus
  STREAM = :deploy_status
  REPO_URL = "https://github.com/carlzulauf/overbee"
  # How long a deploy's taken to be going, unless overbee restarts running
  # what it deployed first, or the deploy failed
  DEPLOYING_FOR = 15.minutes

  # The commit overbee's running, as it was when overbee started
  def self.running_revision
    @running_revision ||= git("rev-parse", "HEAD") || "unknown"
  end

  def self.current
    new(deployed: running_revision, latest: Setting.get(:main_revision), deploying: Setting.get(:deploying))
  end

  # Main's moved, as GitHub says
  def self.main_moved!(sha)
    Setting.set(:main_revision, sha)
  end

  # A deploy of sha's been started
  def self.deploying!(sha)
    Setting.set(:deploying, {"sha" => sha, "at" => Time.current.iso8601})
  end

  # Shows the status as it is now on every page following the stream
  def self.broadcast
    status = current
    Turbo::StreamsChannel.broadcast_replace_to(STREAM, target: DeployStatusComponent::ID, renderable: DeployStatusComponent.new(status:))
    Turbo::StreamsChannel.broadcast_replace_to(STREAM, target: DeployMenuComponent::ID, renderable: DeployMenuComponent.new(status:))
  end

  # git's output in overbee's checkout, or nil when it fails
  def self.git(*args)
    output, status = Open3.capture2e("git", "-C", Rails.root.to_s, *args)
    output.strip if status.success?
  end

  # How many commits each running commit is behind each latest one, as git
  # counted them, which doesn't change
  def self.counts = @counts ||= Concurrent::Map.new

  attr_reader :deployed

  def initialize(deployed:, latest: nil, deploying: nil)
    @deployed = deployed
    @latest = latest.presence
    @deploying = deploying || {}
  end

  def latest = @latest || deployed

  # How many commits what's running is behind main: 0 when it's on it, or
  # ahead, and nil when git can't say, as when main's latest isn't fetched yet
  def behind
    return 0 if latest == deployed
    @behind ||= self.class.counts[[deployed, latest]] ||= self.class.git("rev-list", "--count", "#{deployed}..#{latest}")&.to_i
  end

  def up_to_date? = behind == 0

  # Whether a deploy's going: one was started lately, and overbee isn't yet
  # running what it deployed
  def deploying?
    sha, at = @deploying.values_at("sha", "at")
    return false if sha.blank? || at.blank? || sha == deployed || up_to_date?
    Time.zone.parse(at) > DEPLOYING_FOR.ago
  end

  # Whether this overbee deploys itself (overbee.yml's github_deploys)
  def deployable? = GithubDeploy.deployable?

  def short(sha) = sha.to_s[0, 7]

  def commit_url(sha) = "#{REPO_URL}/commit/#{sha}"
end
