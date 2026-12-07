# The project's pull requests in need of review, as gh last said, each
# linked to GitHub: a line for its number and title and one for its author,
# when it was last updated and its approvals, a column wide, or wider but
# narrower than @2xl (a phone); a row each, wider than that, with a Review
# button last when a review skill's picked. When
# that's stale it's refreshed in its frame, by the stale-refresh
# controller, the old list staying up with ↻ spinning.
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

  # A new chat in the project, its message the review skill and the pull request
  def review_path(pr) = new_host_project_chat_path(host, project, message: widget.review_message(pr))

  def review_button(pr)
    return unless widget.review_message(pr)
    link_to "Review", review_path(pr), class: "btn btn-xs btn-outline shrink-0", data: {turbo_frame: "_top"},
      title: "Start a chat: #{widget.review_message(pr)}"
  end

  # Before the title of one whose review is requested of you
  def star(pr)
    return unless pr.requested
    tag.span("⭐", class: "mr-1", title: "Your review is requested", aria: {label: "Your review is requested"}, role: "img")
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
