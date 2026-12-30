module Rbbot
  module Tools
    # The models spawn_agent can start an agent on, a line each, with the
    # options each takes. A tool of its own, rather than a list in
    # spawn_agent's description, so the prompt stays the same size however
    # many models are enabled, and the list's only read when it's wanted.
    class ListModels < Tool
      concurrent!

      def description(context = nil) = "Lists the models #{tool(:spawn_agent, context)} can start an agent on, with their options."

      def available?(context) = Agents.parent?(context)

      def call(_arguments, context)
        models = LlmModel.pickable.to_a
        return "There are no models to pick." if models.empty?
        default = LlmModel.default
        models.group_by(&:model_server).map do |server, server_models|
          "#{server.name}:\n#{server_models.map { line(it, context.chat, default) }.join("\n")}"
        end.join("\n\n")
      end

      private

      def line(model, chat, default)
        facts = [model.display_name, context_length(model), price(model), effort(model)].compact
        marks = [("you" if model == chat.llm_model), ("default" if model == default)].compact
        "- #{model.slug}: #{facts.join(" · ")}#{" (#{marks.join(", ")})" if marks.any?}"
      end

      def context_length(model)
        length = model.effective_context_length
        "#{LlmModel.short_tokens(length)} context" if length
      end

      def price(model)
        "#{LlmModel.short_price(model.input_price)}/#{LlmModel.short_price(model.output_price)} per M tokens" if model.input_price && model.output_price
      end

      def effort(model)
        "effort: #{ClaudeCli::EFFORTS.join("|")}" if model.model_server.claude?
      end
    end
  end
end
