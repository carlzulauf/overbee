module Rbbot
  module Tools
    # Sends one of the chat's agents a message, from its model: an answer to
    # its question, more to do, or a change of plan. It goes in after the
    # agent's step that's going, as mine do while a model's replying, or
    # starts its next turn, whose reply's reported back (AgentReport). Or
    # stops it.
    class MessageAgent < Tool
      parameters properties: {
        agent: {type: "string", description: "The agent's slug"},
        message: {type: "string", description: "What to tell it"},
        stop: {type: "boolean", description: "Stop what it's doing instead"}
      }, required: %w[agent]

      description <<~TEXT.squish
        Sends one of your agents a message, which it takes after the step it's on, or that starts its next turn,
        whose report then wakes you. Or stops it.
      TEXT

      def available?(context) = Agents.parent?(context)

      def call(arguments, context)
        parent = context.chat
        agent = Agents.find(parent, arguments["agent"]) or return Agents.not_found(parent, arguments["agent"])
        return "Error: `#{agent.slug}` is archived." if agent.archived?
        return stop(agent) if ActiveModel::Type::Boolean.new.cast(arguments["stop"])

        message = arguments["message"].to_s.strip
        return "Error: give a message, or stop: true." if message.empty?
        busy = agent.busy?
        agent.deliver!(Agents.from(parent, message), origin: "parent")
        busy ? "Sent: `#{agent.slug}` takes it after the step it's on." : "Sent: `#{agent.slug}` is working on it."
      end

      private

      def stop(agent)
        return "`#{agent.slug}` isn't working, so there's nothing to stop." unless agent.busy?
        agent.stop!
        "Stopped `#{agent.slug}`."
      end
    end
  end
end
