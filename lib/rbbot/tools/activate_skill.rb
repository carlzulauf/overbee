module Rbbot
  module Tools
    # Loads a skill's instructions. Its description is the catalog of skills,
    # so it's only offered when there are some.
    class ActivateSkill < Tool
      def available?(context) = context.skills.names.any?

      def description(context)
        catalog = context.skills.skills.map { |skill| "- #{skill.name}: #{skill.description}" }.join("\n")
        <<~TEXT.strip
          Loads a skill: instructions for a particular kind of task, with any scripts and
          references it comes with. When a task matches a skill's description, activate it
          before starting. Where a skill says to run a shell command or one of its scripts,
          run it from Ruby with `system` or `Open3` and an argv array.

          The skills:
          #{catalog}
        TEXT
      end

      def parameters(context)
        {"type" => "object", "properties" => {"name" => {"type" => "string", "enum" => context.skills.names, "description" => "The skill's name"}},
         "required" => ["name"]}
      end

      def call(arguments, context)
        name = arguments["name"].to_s
        return "Error: there's no skill named #{name.inspect}." unless context.skills[name]
        return "The #{name} skill is already loaded, earlier in this chat." if context.activated_skills.include?(name)
        context.skills.activate(name, context).tap do |content|
          context.activated_skills << name if content.start_with?("<skill_content")
        end
      end
    end
  end
end
