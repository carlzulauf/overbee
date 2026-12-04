# The project's pull requests in need of review, as gh last said, each
# linked to GitHub: a line for its number and title and one for its author,
# when it was last updated and its approvals, a column wide; a row each,
# wider. When that's stale it's refreshed in its frame, by the
# stale-refresh controller, the old list staying up with ↻ spinning.
class Widgets::PullRequestsComponent < Widgets::BaseComponent
  def result = widget.to_review

  def frame_id = dom_id(widget.record, :frame)

  def path(**params) = host_project_widget_path(host, project, widget.record, **params)

  # What the stale-refresh controller goes by
  def refresh_data
    return {} if widget.unavailable_reason
    {controller: "stale-refresh", stale_refresh_url_value: path(refresh: "stale"),
     stale_refresh_force_url_value: path(refresh: "force"), stale_refresh_stale_value: widget.stale?,
     stale_refresh_auto_value: widget.auto_refresh, stale_refresh_seconds_value: widget.refresh_seconds}
  end

  def approvals(pr) = "#{pr.approvals}/#{widget.approvals}"

  def approvals_title(pr) = "#{pr.approvals} of the #{pluralize(widget.approvals, "approval")} needed"

  def ago(time)
    tag.time("#{time_ago_in_words(time)} ago", datetime: time.iso8601, title: l(time, format: :long))
  end

  def summary
    total = result.total
    return "None need review" if total.zero?
    shown = result.pull_requests.size
    (shown < total) ? "#{shown} of the #{total} that need review" : "#{pluralize(total, "needs", plural: "need")} review"
  end
end
