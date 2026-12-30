module Rbbot
  module Tools
    # The chat's agents, as its model may lose track of them, after it's
    # compacted, say: each one's slug, title, model and what it's doing,
    # with the start of what it said last, or the question it's asked.
    class ListAgents < Tool
      concurrent!

      description "Lists your agents, with what each is doing."

      def available?(context) = Agents.parent?(context)

      def call(_arguments, context)
        agents = context.chat.children.active.includes(:pending_waits).to_a
        archived = context.chat.children.archived.count
        return "You have no agents#{" but archived ones" if archived.positive?}." if agents.empty?
        lines = agents.map { line(it) }
        lines << "(#{archived} more archived.)" if archived.positive?
        lines.join("\n")
      end

      private

      def line(agent)
        effort = ", effort #{agent.effort}" if agent.claude?
        "- `#{agent.slug}`: #{agent.title_or_default} (#{agent.model_display_name}#{effort}). #{state(agent)}"
      end

      def state(agent)
        return "Asked you: #{question(agent)}" if agent.awaiting_parent?
        case agent.status
        when "generating" then "Working."
        when "waiting" then "Waiting for my approval."
        when "failed" then "Failed: #{agent.error.to_s.squish.truncate(200)}"
        else
          waiting = agent.waiting_on_wait? ? "Waiting to be woken by its wait. " : ""
          stopped = (agent.status == "interrupted") ? "Stopped. " : "Idle. "
          "#{waiting.presence || stopped}Said last: #{said_last(agent)}"
        end
      end

      def said_last(agent)
        text = agent.messages.where(role: "assistant").where.not(content: [nil, ""]).last&.content
        text ? text.squish.truncate(160) : "nothing"
      end

      # The message_parent question it asked last
      def question(agent)
        call = ToolCall.joins(:message).where(messages: {chat_id: agent.id}, name: "message_parent").order(:id).last
        call ? call.arguments["message"].to_s.squish.truncate(300) : "(its question)"
      end
    end
  end
end
