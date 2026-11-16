# A server in the Models page's list, linking to its models, with how many are
# enabled out of how many it has, or for OpenRouter how many are configured
class ModelServerItemComponent < ViewComponent::Base
  def initialize(server:, current: false)
    @server, @current = server, current
  end

  def call
    tag.li(id: dom_id(@server, :item)) do
      link_to model_server_path(@server), class: ("menu-active" if @current), aria: { current: ("page" if @current) } do
        safe_join([
          tag.span(@server.name, class: "truncate"),
          tag.span(@server.kind_name, class: "mr-auto text-xs opacity-60"),
          counts,
        ])
      end
    end
  end

  private

  def counts
    enabled, total = @server.model_counts
    if @server.openrouter?
      tag.span(enabled, class: "text-xs tabular-nums opacity-80", title: "#{helpers.pluralize(enabled, "model")} configured")
    else
      tag.span("#{enabled} / #{total}", class: "text-xs tabular-nums opacity-80", title: "#{enabled} of #{total} enabled")
    end
  end
end
