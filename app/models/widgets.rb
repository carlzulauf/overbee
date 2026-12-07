# The widgets a project's page can have, each a kind of Widgets::Base with
# a component of the same name in app/components/widgets, which renders it
# in a WidgetCardComponent. To add a kind, write those two and name it here,
# in the order the page's cog menu lists them, and a new page has the
# default ones.
module Widgets
  KINDS = %w[
    Widgets::About
    Widgets::Files
    Widgets::RubyProcesses
    Widgets::PullRequests
    Widgets::Notes
    Widgets::ShowFile
    Widgets::DownloadVideo
  ]

  # Every kind, by its key (as Widgets::PullRequests is pull_requests)
  def self.kinds = KINDS.map(&:constantize).index_by(&:kind)

  def self.find(kind) = kinds[kind.to_s]

  # The first time a project's page opens, it gets the default widgets, in
  # order. It's only done once, so the ones taken off stay off.
  def self.set_up(project)
    return if project.widgets_set_up_at
    project.transaction do
      kinds.each_value { |kind| project.widgets.create!(kind: kind.kind) if kind.default }
      project.update!(widgets_set_up_at: Time.current)
    end
  end
end
