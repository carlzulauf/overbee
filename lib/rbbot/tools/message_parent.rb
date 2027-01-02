module Rbbot
  module Tools
    # An agent's message to the chat whose model started it (see
    # doc/ongoing/sub-agents/index.html): a question, after which the agent ends its
    # turn without a report, as the question's its report, until the parent's
    # answer starts its next turn; or something else for it, as what I said
    # in a turn I started, which isn't reported. It wakes the parent, or waits
    # in its queue while it's replying, as a report does.
    class MessageParent < Tool
      parameters properties: {
        message: {type: "string", description: "What to tell it"},
        question: {type: "boolean", description: "It's a question, to be answered before you go on"}
      }, required: %w[message]

      description <<~TEXT.squish
        Sends a message to the model in the chat that started you. With question, end your turn after it: its answer
        starts your next.
      TEXT

      def available?(context) = Agents.child?(context)

      def call(arguments, context)
        chat = context.chat
        parent = chat.parent
        return "Error: the chat that started you is gone." if parent.nil?
        return "Error: the chat that started you is archived." if parent.archived?
        message = arguments["message"].to_s.strip
        return "Error: give a message." if message.empty?

        question = ActiveModel::Type::Boolean.new.cast(arguments["question"])
        chat.update!(awaiting_parent: true) if question
        parent.deliver!(content(chat, message, question), origin: "overbee")
        question ? "Asked. End your turn now: the answer will come as a message." : "Sent."
      end

      private

      def content(chat, message, question)
        "#{Chat::SENT_BY_OVERBEE} Your agent `#{chat.slug}` #{question ? "asks" : "says"}:\n\n#{message}"
      end
    end
  end
end
