# The project's pull requests in need of review: open, not drafts, and with
# fewer approvals than it takes, last updated first. GitHub is asked with
# gh, on the project's host, as whoever's signed in to gh there.
class Widgets::PullRequests < Widgets::Base
  self.title = "PRs to review"
  self.description = "Open pull requests on GitHub, not drafts, that still need approvals"
  self.lazy = true

  # How many gh is asked for, the most recently updated first
  FETCH = 100
  FIELDS = "number,title,url,author,isDraft,updatedAt,latestReviews"

  setting :approvals, :integer, default: 2, label: "Approvals needed", min: 1,
    hint: "A pull request with this many approvals no longer needs review"
  setting :limit, :integer, default: 10, label: "Show at most", min: 1, max: FETCH

  validates :approvals, numericality: {only_integer: true, greater_than: 0}
  validates :limit, numericality: {only_integer: true, in: 1..FETCH}

  PullRequest = Data.define(:number, :title, :url, :author, :updated_at, :approvals)
  # The ones to show, how many need review in all, or what went wrong
  Result = Data.define(:pull_requests, :total, :error) do
    def initialize(pull_requests: [], total: 0, error: nil) = super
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

  def to_review
    @to_review ||= fetch
  end

  private

  def fetch
    return Result.new(error: unavailable_reason) unless repo
    result = project.host.run("gh", "pr", "list", "--repo", repo, "--state", "open", "--limit", FETCH.to_s,
      "--search", "draft:false sort:updated-desc", "--json", FIELDS, timeout: 20)
    unless result.success?
      return Result.new(error: "gh couldn't list #{repo}'s pull requests on #{project.host.name}. " \
        "Is it installed there, and signed in? (gh auth status)")
    end
    needing = self.class.needing_review(JSON.parse(result.output), approvals)
    Result.new(pull_requests: needing.first(limit), total: needing.size)
  rescue JSON::ParserError
    Result.new(error: "gh's answer for #{repo} wasn't the JSON expected")
  end
end
