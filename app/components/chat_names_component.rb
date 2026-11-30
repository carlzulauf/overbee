# The chat's title and slug in its ⋮ menu, each saved by hand, or written
# again by Regenerate, as far as they aren't custom (see Chat#retitle!),
# and the command that resumes it in a terminal. Replaced whole as a job
# writes them (Chat#broadcast_names).
class ChatNamesComponent < ApplicationComponent
  def self.target(chat) = dom_id(chat, :names)

  def initialize(chat:)
    @chat = chat
  end

  def chat_path(action) = polymorphic_path([@chat.project.host, @chat.project, @chat], action:)

  def both_custom? = @chat.title_custom? && @chat.slug_custom?

  def custom_badge(custom)
    return unless custom
    tag.span("custom", class: "badge badge-xs badge-ghost font-normal normal-case",
      title: "Set by hand, so it's only written again once it's cleared")
  end

  # Beside the title and the slug, each: it writes both again, by the
  # chat-retitle form ChatMenuComponent has outside the menu
  def regenerate_button
    title = both_custom? ? "Both are custom: clear one, and save, to have it written again" : "Write the title and slug again, as far as they aren't custom"
    tag.button(type: "submit", form: "chat-retitle", class: "btn btn-sm btn-ghost btn-square", title:,
      aria: {label: "Regenerate title and slug"}, disabled: both_custom?) do
      # Heroicons' arrow-path
      tag.svg(tag.path("stroke-linecap": "round", "stroke-linejoin": "round",
        d: "M16.023 9.348h4.992v-.001M2.985 19.644v-4.992m0 0h4.992m-4.993 0 3.181 3.183a8.25 8.25 0 0 0 13.803-3.7M4.031 9.865a8.25 8.25 0 0 1 13.803-3.7l3.181 3.182m0-4.991v4.99"),
        xmlns: "http://www.w3.org/2000/svg", fill: "none", viewBox: "0 0 24 24", "stroke-width": "2", stroke: "currentColor",
        class: "size-4", "aria-hidden": "true")
    end
  end
end
