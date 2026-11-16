# The Models page's right column: the chosen server, with buttons to refresh,
# edit and delete it, and its models, narrowed by a filter box. For
# OpenRouter, the models configured, and its catalog to configure more from.
class LlmModelListComponent < ViewComponent::Base
  def initialize(server:, editing: false)
    @server, @editing = server, editing
  end

  def menu_id
    "model-server-menu"
  end

  def refreshed
    @server.refreshed_at ? "Refreshed #{time_ago_in_words(@server.refreshed_at)} ago" : "Never refreshed"
  end
end
