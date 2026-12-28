require "erb"

module Rbbot
  # A prompt written as ERB, such as instructions.md.erb, rendered for a
  # chat's context. It names tools with tool(:read_file), as the model's
  # given them (see Context#tool), and can keep a part to some models with
  # the context, as in <% if context.claude? %> or <% if context.images? %>.
  # Lines of ERB alone end in -%>, so they leave no blank line behind.
  class Prompt
    attr_reader :context

    def self.render(path, context)
      new(context).render(Pathname(path).read, filename: path.to_s)
    end

    def initialize(context)
      @context = context
    end

    def render(template, filename: nil)
      erb = ERB.new(template, trim_mode: "-")
      erb.filename = filename
      erb.result(binding)
    end

    def tool(name) = Tools.named(name, claude: context&.claude?, context:)
  end
end
