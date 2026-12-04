# The project's pull requests to review: the open ones whose review is
# requested of whoever's signed in to gh (starred, and first), then those in
# need of review: open, not drafts, and with fewer approvals than it takes.
# Each group is last updated first. GitHub is asked with gh, on the
# project's host, as whoever's signed in to gh there.
#
# What gh last said is kept (Rails.cache, for the repository on the host),
# so the page shows it at once. Once it's older than refresh_seconds, it's
# refreshed as the page opens, and with auto-refresh on, as it ages, while
# the old list stays up (Widgets::PullRequestsComponent).
class Widgets::PullRequests < Widgets::Base
  self.title = "PRs to review"
  self.description = "Open pull requests on GitHub your review's requested on, then those that still need approvals"

  # How many gh is asked for, the most recently updated first
  FETCH = 100
  FIELDS = "number,title,url,author,isDraft,updatedAt,latestReviews"
  # What gh said is kept this long past its refresh, to show while it's refreshed
  KEPT = 1.week
  # How many of the project's chats are looked through for its skills
  RECENT_CHATS = 20

  setting :approvals, :integer, default: 2, label: "Approvals needed", min: 1,
    hint: "A pull request with this many approvals no longer needs review"
  setting :limit, :integer, default: 10, label: "Show at most", min: 1, max: FETCH
  setting :auto_refresh, :boolean, default: true, label: "Auto-refresh", field: false
  setting :refresh_seconds, :integer, default: 300, label: "Refresh", min: 30, max: 3600, field: :refresh, toggle: :auto_refresh,
    hint: "Seconds. Once what GitHub said is older, it's refreshed as the page opens, and with Auto on, as it ages."

  setting :review_skill, :string, label: "Review skill", choices: :review_skill_choices,
    hint: "Puts a Review button on each pull request, which starts a chat with this skill and the pull request's URL"

  validates :approvals, numericality: {only_integer: true, greater_than: 0}
  validates :limit, numericality: {only_integer: true, in: 1..FETCH}
  validates :refresh_seconds, numericality: {only_integer: true, in: 30..3600}

  # requested: whether the review of whoever's signed in to gh is requested
  PullRequest = Data.define(:number, :title, :url, :author, :updated_at, :approvals, :requested) do
    def initialize(requested: false, **) = super
  end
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
  # needed, last updated first
  def self.needing_review(list, needed)
    list.filter_map do |pr|
      next if pr["isDraft"]
      pull = pull_request(pr)
      pull unless pull.approvals >= needed
    end.sort_by { -it.updated_at.to_f }
  end

  # Those whose review is requested of whoever's signed in to gh, however
  # many approvals they have, then the rest of those needing review, each
  # group last updated first
  def self.to_review(list, requested, needed)
    mine = requested.map { pull_request(it, requested: true) }.sort_by { -it.updated_at.to_f }
    numbers = mine.map(&:number)
    mine + needing_review(list, needed).reject { numbers.include?(it.number) }
  end

  # One from gh's JSON. A reviewer's approval counts only while it's their
  # latest review, and once however many times they approved.
  def self.pull_request(pr, requested: false)
    approvers = Array(pr["latestReviews"]).select { it["state"] == "APPROVED" }.map { it.dig("author", "login") }.uniq
    PullRequest.new(number: pr["number"], title: pr["title"], url: pr["url"], author: pr.dig("author", "login"),
      updated_at: Time.zone.parse(pr["updatedAt"].to_s), approvals: approvers.size, requested:)
  end

  def repo = project.github_repo

  def repo_url = "https://github.com/#{repo}"

  # GitHub's own list of them, as near as its search can say
  def pulls_url = "#{repo_url}/pulls?q=#{CGI.escape("is:pr is:open draft:false sort:updated-desc")}"

  # What gh last said for the repository on the project's host: its list,
  # those whose review is requested of whoever's signed in there, and when
  def cached
    return @cached if defined?(@cached)
    @cached = (Rails.cache.read(cache_key) if repo)
  end

  # Whether it's older than refresh_seconds, or there's none, or it's from
  # before review requests were asked for
  def stale? = cached.nil? || !cached.key?(:requested) || cached[:at] < refresh_seconds.seconds.ago

  # Asks gh again, if what it said is stale, or it's forced to
  def refresh!(force: false)
    return unless repo
    return unless force || stale?
    result = gh_pr_list("draft:false sort:updated-desc")
    requested = gh_pr_list("review-requested:@me sort:updated-desc") if result.success?
    unless result.success? && requested.success?
      return @error = "gh couldn't list #{repo}'s pull requests on #{project.host.name}. " \
        "Is it installed there, and signed in? (gh auth status)"
    end
    @cached = {list: JSON.parse(result.output), requested: JSON.parse(requested.output), at: Time.current}
    Rails.cache.write(cache_key, @cached, expires_in: KEPT)
  rescue JSON::ParserError
    @error = "gh's answer for #{repo} wasn't the JSON expected"
  end

  # The skills a review can start with: the server's, and those the
  # project's recent chats found in it, review skills first, then by name
  def self.skill_names(project)
    environments = project.persisted? ? project.chats.where.not(environment: nil).order(updated_at: :desc).limit(RECENT_CHATS).pluck(:environment) : []
    catalogs = [Rbbot::SkillCatalog.new, *environments.filter_map { Rbbot::SkillCatalog.new(it["skills"], server: {}) if it.is_a?(Hash) }]
    disabled = ContextToggle.disabled(:skill)
    sort_skills(catalogs.flat_map(&:names).uniq.reject { disabled.include?(it) })
  end

  # Those matching /review/i first, each group by name
  def self.sort_skills(names) = names.sort_by { [it.match?(/review/i) ? 0 : 1, it] }

  # The settings' select: none, or a skill, the one picked kept even if
  # it's no longer found
  def review_skill_choices
    names = self.class.skill_names(project)
    names = self.class.sort_skills(names | [review_skill]) if review_skill.present?
    [["None", ""], *names.map { [it, it] }]
  end

  # The first message of a chat reviewing it, with the skill picked
  def review_message(pr)
    "/#{review_skill} #{pr.url}" if review_skill.present?
  end

  def to_review
    return Result.new(error: unavailable_reason) unless repo
    return Result.new(error: @error) unless cached
    needing = self.class.to_review(cached[:list], cached[:requested] || [], approvals)
    Result.new(pull_requests: needing.first(limit), total: needing.size, fetched_at: cached[:at], error: @error)
  end

  private

  def cache_key = ["widgets/pull_requests", project.host.name, repo]

  # The repository's open pull requests matching search, as gh's JSON
  def gh_pr_list(search)
    project.host.run("gh", "pr", "list", "--repo", repo, "--state", "open", "--limit", FETCH.to_s,
      "--search", search, "--json", FIELDS, timeout: 20)
  end
end
