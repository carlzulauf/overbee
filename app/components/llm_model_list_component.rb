# The Models page's right column: the chosen server, with buttons to refresh,
# edit and delete it, and its models, narrowed by a filter box. For
# OpenRouter, the models configured, and its catalog to configure more from.
# For Claude, the account it's signed in to, over its few models.
class LlmModelListComponent < ApplicationComponent
  def initialize(server:, editing: false)
    @server, @editing = server, editing
  end

  def menu_id
    "model-server-menu"
  end

  def refreshed
    @server.refreshed_at ? "Refreshed #{time_ago_in_words(@server.refreshed_at)} ago" : "Never refreshed"
  end

  def refresh_title
    if @server.openrouter? then "Fetch the catalog again"
    elsif @server.claude? then "Ask claude whether it's signed in again"
    else "Fetch the model list again"
    end
  end

  def form
    @server.claude? ? ClaudeServerFormComponent.new(server: @server, open: @editing) : ModelServerFormComponent.new(server: @server, open: @editing)
  end
end
