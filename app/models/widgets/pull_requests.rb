# The project's pull requests in need of review: open, not drafts, and with
# fewer approvals than it takes, last updated first. GitHub is asked with
# gh, on the project's host, as whoever's signed in to gh there.
#
# What gh last said is kept (Rails.cache, for the repository on the host),
# so the page shows it at once. Once it's older than refresh_seconds, it's
# refreshed as the page opens, and with auto-refresh on, as it ages, while
# the old list stays up (Widgets::PullRequestsComponent).
class Widgets::PullRequests < Widgets::Base
  self.title = "PRs to review"
  self.description = "Open pull requests on GitHub, not drafts, that still need approvals"

  # How many gh is asked for, the most recently updated first
  FETCH = 100
  FIELDS = "number,title,url,author,isDraft,updatedAt,latestReviews"
  # What gh said is kept this long past its refresh, to show while it's refreshed
  KEPT = 1.week

  setting :approvals, :integer, default: 2, label: "Approvals needed", min: 1,
    hint: "A pull request with this many approvals no longer needs review"
  setting :limit, :integer, default: 10, label: "Show at most", min: 1, max: FETCH
  setting :auto_refresh, :boolean, default: true, label: "Auto-refresh", field: false
  setting :refresh_seconds, :integer, default: 300, label: "Refresh", min: 30, max: 3600, field: :refresh, toggle: :auto_refresh,
    hint: "Seconds. Once what GitHub said is older, it's refreshed as the page opens, and with Auto on, as it ages."

  validates :approvals, numericality: {only_integer: true, greater_than: 0}
  validates :limit, numericality: {only_integer: true, in: 1..FETCH}
  validates :refresh_seconds, numericality: {only_integer: true, in: 30..3600}

  PullRequest = Data.define(:number, :title, :url, :author, :updated_at, :approvals)
  # The ones to show, how many need review in all, when GitHub said so,
  # and what went wrong, if the last refresh failed
  Result = Data.define(:pull_requests, :total, :fetched_at, :error) do
    def initialize(pull_requests: [], total: 0, fetched_at: nil, error: nil) = super

    def loaded? = fetched_at.present?
  end

  def self.unavailable_reason(project)
    "#{project.name} isn't hosted on GitHub" unless project.github_repo
  end

  # Those in gh's JSON that aren't drafts and have fewer approvals than
  # needed, last updated first. A reviewer's approval counts only while it's
  # their latest review, and once however many times they approved.
  def self.needing_review(list, needed)
    list.filter_map do |pr|
      next if pr["isDraft"]
      approvers = Array(pr["latestReviews"]).select { it["state"] == "APPROVED" }.map { it.dig("author", "login") }.uniq
      next if approvers.size >= needed
      PullRequest.new(number: pr["number"], title: pr["title"], url: pr["url"], author: pr.dig("author", "login"),
        updated_at: Time.zone.parse(pr["updatedAt"].to_s), approvals: approvers.size)
    end.sort_by { -it.updated_at.to_f }
  end

  def repo = project.github_repo

  def repo_url = "https://github.com/#{repo}"

  # GitHub's own list of them, as near as its search can say
  def pulls_url = "#{repo_url}/pulls?q=#{CGI.escape("is:pr is:open draft:false sort:updated-desc")}"

  # What gh last said for the repository on the project's host: its list,
  # and when
  def cached
    return @cached if defined?(@cached)
    @cached = (Rails.cache.read(cache_key) if repo)
  end

  # Whether it's older than refresh_seconds, or there's none
  def stale? = cached.nil? || cached[:at] < refresh_seconds.seconds.ago

  # Asks gh again, if what it said is stale, or it's forced to
  def refresh!(force: false)
    return unless repo
    return unless force || stale?
    result = project.host.run("gh", "pr", "list", "--repo", repo, "--state", "open", "--limit", FETCH.to_s,
      "--search", "draft:false sort:updated-desc", "--json", FIELDS, timeout: 20)
    unless result.success?
      return @error = "gh couldn't list #{repo}'s pull requests on #{project.host.name}. " \
        "Is it installed there, and signed in? (gh auth status)"
    end
    @cached = {list: JSON.parse(result.output), at: Time.current}
    Rails.cache.write(cache_key, @cached, expires_in: KEPT)
  rescue JSON::ParserError
    @error = "gh's answer for #{repo} wasn't the JSON expected"
  end

  def to_review
    return Result.new(error: unavailable_reason) unless repo
    return Result.new(error: @error) unless cached
    needing = self.class.needing_review(cached[:list], approvals)
    Result.new(pull_requests: needing.first(limit), total: needing.size, fetched_at: cached[:at], error: @error)
  end

  private

  def cache_key = ["widgets/pull_requests", project.host.name, repo]
end
