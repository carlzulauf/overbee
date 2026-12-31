module Rbbot
  # An Rbbot::Tool as a RubyLLM::Tool, bound to a context, for a chat run by
  # RubyLLM:
  #
  #   chat.with_tools(*Rbbot::RubyLlmTool.for(context))
  #
  # Approval, unless the context approves everything (auto-run, which
  # Context#request_approval checks at each call), is asked
  # with RubyLLM's Tool#ask. The call pauses, the chat is #waiting?, and
  # chat.pending_questions holds the question, which the GUI answers with
  # "decision" ("run" or "reject") and an optional "reason". The next
  # chat.complete runs the tool again from the top: linting is quick and
  # repeatable, and nothing runs or is recorded before the answer, so that's
  # safe. No thread waits on the click.
  class RubyLlmTool < RubyLLM::Tool
    def self.for(context)
      Tools.available(context).map { |tool| new(tool, context) }
    end

    attr_reader :tool, :context

    def initialize(tool, context)
      super()
      @tool = tool
      @context = context
    end

    def name = tool.name
    def description = tool.description(context)
    def parameters_schema = tool.parameters(context)

    def execute(**arguments)
      arguments = arguments.stringify_keys
      missing = tool.missing(arguments, context)
      return "Error: #{name} needs #{missing.to_sentence}." if missing.any?
      result = with_approver { tool.call(arguments, context) }
      # The model isn't asked again once the round's done: the chat's
      # compacted first (see ChatReply#compaction_check?)
      return halt(result) if context.compaction_check&.call(result.to_s)
      result
    end

    # Asks for an approval in the chat, through RubyLLM
    def ask_approval(kind, payload)
      answer = ask(self.class.question(kind, payload)) do
        string :decision, enum: %w[run reject], description: "Run it, or reject it"
        string :reason, required: false, description: "Why it's rejected, for the model"
      end
      return Approval.reject("I declined it") if answer.nil?
      answer = answer.to_h.stringify_keys
      (answer["decision"] == "run") ? Approval.approve : Approval.reject(answer["reason"])
    end

    # What the person is asked, in Markdown
    def self.question(kind, payload)
      case kind
      when :edit
        "Edit #{payload[:path]}?\n\n```diff\n#{payload[:diff].chomp}\n```"
      when :transfer, :wait
        "#{payload[:summary]}?\n\n```ruby\n#{payload[:source].chomp}\n```"
      when :share
        "#{payload[:summary]}?"
      when :connector
        "Call #{payload[:connector]}'s #{payload[:tool]}?\n\n```json\n#{JSON.pretty_generate(payload[:arguments].to_h)}\n```"
      else
        "Run this script?\n\n```ruby\n#{payload[:source].chomp}\n```"
      end
    end

    private

    # For this call's thread alone, as calls can run at once
    def with_approver(&)
      return yield if context.approver == Approval::AUTO
      context.with_approver(->(kind, payload, _context) { ask_approval(kind, payload) }, &)
    end
  end
end
