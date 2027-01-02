module Rbbot
  module Tools
    # Starts an agent: a child chat, in the same project, nested under this
    # one in the sidebar, where I can watch it, approve its scripts and
    # message it, with the task as its first message, from this chat's model
    # (see doc/ongoing/sub-agents/index.html). It doesn't wait for the agent: the
    # model ends its turn, and the agent's report wakes it (AgentReport), so
    # nothing's held in a thread that a restart would cut short.
    #
    # The agent takes the parent's model and effort, unless it's given
    # others, and the parent's Auto and connectors, which it can have less
    # of but never more, so a chat whose scripts wait on my approval can't
    # start one whose scripts don't. Agents can't start agents.
    class SpawnAgent < Tool
      def parameters(context = nil)
        list_models = tool(:list_models, context)
        {
          "type" => "object",
          "properties" => {
            "task" => {"type" => "string", "description" => "The agent's first message: its task"},
            "title" => {"type" => "string", "description" => "Its title in the sidebar. Without one, it's made from the task."},
            "model" => {"type" => "string", "description" => "A model's slug, from #{list_models}. Your own model by default."},
            "effort" => {"type" => "string", "description" => "The model's effort, if it takes one (#{list_models}). Yours by default."},
            "auto_run" => {"type" => "boolean", "description" => "Whether its scripts run without my approval. Only if yours do, which is the default."},
            "connectors" => {"type" => "array", "items" => {"type" => "string"}, "description" => "Names of your connectors it gets. All of yours by default."}
          },
          "required" => %w[task]
        }
      end

      def description(context = nil)
        <<~TEXT.squish
          Starts an agent: a chat of its own in this project, shown under this one, which I can see and message
          too. It doesn't wait: end your turn, and its report wakes you, as a message, when it finishes. Agents can't
          start agents. #{tool(:list_models, context)} lists the models.
        TEXT
      end

      def available?(context) = Agents.parent?(context)

      def call(arguments, context)
        parent = context.chat
        task = arguments["task"].to_s.strip
        return "Error: give the task." if task.empty?
        limit = Setting.agent_limit
        working = parent.busy_children.count
        return "Error: #{working} of your agents are working, which is as many as you can have at once. Wait for a report." if working >= limit

        model, error = model(arguments["model"], parent, context)
        return error if error
        effort, error = effort(arguments["effort"], model, parent, context)
        return error if error
        auto_run, error = auto_run(arguments["auto_run"], parent)
        return error if error
        connector_ids, error = connector_ids(arguments["connectors"], parent)
        return error if error

        child = spawn(parent, task, arguments["title"], model:, effort:, auto_run:, connector_ids:, tool_call_id: context.tool_call_id)
        started(child, parent, effort_given: arguments["effort"].present?)
      end

      private

      def spawn(parent, task, title, model:, effort:, auto_run:, connector_ids:, tool_call_id:)
        title = title.to_s.squish.presence
        child = parent.project.chats.create!(parent:, spawned_by_tool_call_id: tool_call_id, llm_model: model, effort:, auto_run:,
          connector_ids:, title: (title || task.squish).truncate(Chat::TITLE_LENGTH), title_custom: title.present?)
        child.ask!(Agents.from(parent, task), origin: "parent")
        child.retitle_later! if title.nil? && LlmModel.summarizer
        child
      end

      def model(slug, parent, context)
        return [parent.usable_model, nil] if slug.blank? && parent.usable_model
        model = LlmModel.pickable.find_by(slug: slug.to_s.strip)
        return [model, nil] if model
        [nil, "Error: there's no model `#{slug}` to pick. #{tool(:list_models, context)} lists them."]
      end

      def effort(effort, model, parent, context)
        return [(model.model_server.claude? && parent.claude?) ? parent.effort : Chat.column_defaults["effort"], nil] if effort.blank?
        unless model.model_server.claude?
          return [nil, "Error: #{model.display_name} takes no effort. #{tool(:list_models, context)} lists the options each model takes."]
        end
        return [effort, nil] if effort.in?(ClaudeCli::EFFORTS)
        [nil, "Error: the effort must be one of #{ClaudeCli::EFFORTS.join(", ")}."]
      end

      def auto_run(value, parent)
        return [parent.auto_run?, nil] if value.nil?
        auto_run = ActiveModel::Type::Boolean.new.cast(value)
        return [nil, "Error: its scripts can only run without my approval if yours do, and yours wait for it."] if auto_run && !parent.auto_run?
        [auto_run, nil]
      end

      def connector_ids(names, parent)
        connectors = parent.connectors.to_a
        return [connectors.map(&:id), nil] if names.nil?
        names = Array(names).map { it.to_s.strip }
        chosen = connectors.select { it.name.in?(names) }
        unknown = names - chosen.map(&:name)
        return [chosen.map(&:id), nil] if unknown.empty?
        yours = connectors.any? ? "Yours are: #{connectors.map(&:name).join(", ")}." : "You have none."
        [nil, "Error: you don't have #{unknown.to_sentence}, so it can't either. #{yours}"]
      end

      def started(child, parent, effort_given:)
        effort = ", effort #{child.effort}#{" (yours)" if !effort_given && parent.claude?}" if child.claude?
        "Started `#{child.slug}` on #{child.model_display_name}#{effort}. Its report will arrive as a message."
      end
    end
  end
end
