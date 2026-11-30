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
    tag.button(icon(:arrow_path), type: "submit", form: "chat-retitle", class: "btn btn-sm btn-ghost btn-square", title:,
      aria: {label: "Regenerate title and slug"}, disabled: both_custom?)
  end
end
