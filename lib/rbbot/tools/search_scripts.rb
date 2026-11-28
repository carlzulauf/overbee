module Rbbot
  module Tools
    # Full-text search over the scripts models have run, in any chat, so a
    # model can find how something was done before
    class SearchScripts < Tool
      LIMIT = 10

      parameters properties: {
        query: {type: "string", description: "Words to search for"},
        limit: {type: "integer", description: "How many scripts to return, at most #{LIMIT}"},
        id: {type: "integer", description: "A script's id, to read it whole"}
      }
      concurrent!

      def description(context = nil)
        <<~TEXT.squish
          Searches every Ruby script models have run with #{tool(:execute_ruby, context)}, in this chat and
          others, by words in the script or its output. Use it to find how a similar task
          was done before, and reuse what worked. Returns the best matches, each with
          where and when it ran, its exit status, and a snippet of where it matched.
          Words match as prefixes, and each must appear. Give an id instead of a query to
          read that script whole, with its output.
        TEXT
      end

      def call(arguments, _context)
        return show(arguments["id"]) if arguments["id"]
        return "Error: give a query, or a script's id." if arguments["query"].blank?
        limit = (arguments["limit"] || LIMIT).to_i.clamp(1, LIMIT)
        scripts = Script.by_models.search(arguments["query"]).limit(limit).to_a
        return "No scripts match." if scripts.empty?
        scripts.map { |script| entry(script) }.join("\n\n")
      end

      private

      def show(id)
        script = Script.by_models.find_by(id:) or return "Error: there's no script #{id}."
        <<~TEXT.strip
          #{entry_heading(script)}
          ```ruby
          #{script.source_run.chomp}
          ```
          Output:
          ```
          #{Rbbot.truncate(script.output, Rbbot::OUTPUT_LIMIT / 2).chomp}
          ```
        TEXT
      end

      def entry_heading(script)
        status = (script.status == "ran") ? "exit #{script.exit_status}" : script.status.humanize(capitalize: false)
        "Script #{script.id}, on #{script.host_name} in #{script.directory}, #{script.created_at.to_date.iso8601}, #{status}:"
      end

      def entry(script)
        "#{entry_heading(script)}\n#{script.snippet}"
      end
    end
  end
end
