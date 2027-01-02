module Rbbot
  # What the agent tools share (spawn_agent, message_agent, list_agents,
  # list_models and message_parent; see doc/ongoing/sub-agents/index.html): a chat
  # whose model starts agents is their parent, and each agent is a child
  # chat, in the same project, that the parent's model refers to by its slug.
  module Agents
    module_function

    # Whether the context's chat can have agents: it's a chat, and not an
    # agent itself, as agents have none of their own
    def parent?(context) = context.chat.is_a?(Chat) && !context.chat.child?

    def child?(context) = context.chat.is_a?(Chat) && context.chat.child?

    # One of the parent's agents, by its slug, or one it had, or its id
    def find(parent, name)
      name = name.to_s.strip.delete_prefix("`").delete_suffix("`")
      chat = Chat.find_by_slug(name) || (Chat.find_by(id: name) if name.match?(/\A\d+\z/))
      chat if chat&.parent_id == parent.id
    end

    def not_found(parent, name)
      names = parent.children.active.pluck(:slug)
      known = names.any? ? " Yours are: #{names.map { "`#{it}`" }.join(", ")}." : " You have none."
      "Error: you have no agent `#{name}`.#{known}"
    end

    # A message overbee sends from one chat's model to another's
    def from(chat, text) = "#{Chat::SENT_BY_OVERBEE} From the model in chat `#{chat.slug}` (#{chat.model_display_name}):\n\n#{text}"
  end
end
