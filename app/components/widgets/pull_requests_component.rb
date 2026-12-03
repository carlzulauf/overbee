# The project's pull requests in need of review, from gh, each linked to
# GitHub: a line for its number and title and one for its author, when
# it was last updated and its approvals, a column wide; a row each,
# wider. What went wrong, if gh couldn't say.
class Widgets::PullRequestsComponent < Widgets::BaseComponent
  def result = widget.to_review

  def approvals(pr) = "#{pr.approvals}/#{widget.approvals}"

  def approvals_title(pr) = "#{pr.approvals} of the #{pluralize(widget.approvals, "approval")} needed"

  def updated(pr)
    tag.time("#{time_ago_in_words(pr.updated_at)} ago", datetime: pr.updated_at.iso8601, title: l(pr.updated_at, format: :long))
  end

  def summary
    total = result.total
    return "None need review" if total.zero?
    shown = result.pull_requests.size
    (shown < total) ? "#{shown} of the #{total} that need review" : "#{pluralize(total, "needs", plural: "need")} review"
  end
end
