module Rbbot
  module Tools
    # Full-text search over chats' history (see HistorySearch): this
    # project's by default, other projects' or every one's when asked, and
    # chats named by id or slug wherever they are. It reads an entry whole
    # by its ref, or a chat from start to end, a page at a time. Times are
    # shown, and taken, at the chat's host's offset, as its system prompt
    # gives the time.
    class SearchHistory < Tool
      LIMIT = 10
      # How much of a chat a page shows, in characters, and of each part of
      # an entry on it (a message, a script's source or its output)
      PAGE = 15_000
      ENTRY_LIMIT = 2000

      parameters properties: {
        query: {type: "string", description: "Words to search for"},
        kinds: {type: "array", items: {type: "string", enum: HistorySearch::KINDS},
                description: "Only these: message (what was said), thinking (the model's), script (execute_ruby's, with output), tool (other tools' calls)"},
        chats: {type: "array", items: {type: "string"}, description: "Only these chats, by id or slug, from any project; \"current\" is this one"},
        projects: {type: "array", items: {type: "string"}, description: "Projects to search, by name, in place of this one; [\"all\"] for every project"},
        since: {type: "string", description: "From this date or time on (2026-12-01, or 2026-12-01T09:00)"},
        until: {type: "string", description: "Before this time, or up to the end of this date"},
        limit: {type: "integer", description: "How many matches to return, at most #{LIMIT}"},
        id: {type: "string", description: "An entry's id, as results give it (script:812), to read it whole"},
        chat: {type: "string", description: "A chat's id or slug, or \"current\", to read its history in order rather than search"},
        offset: {type: "integer", description: "The number of the chat's first entry to read, 1 by default"}
      }
      concurrent!

      def description(context = nil)
        <<~TEXT.squish
          Searches the history of this project's chats, archived ones included: what was said,
          the model's thinking, the Ruby scripts run with #{tool(:execute_ruby, context)} and their
          output, and other tools' calls and results. Use it to find how something was done
          before and reuse what worked, what was decided in another chat, or what this chat
          said before it was compacted. Returns the best matches, each with its id, chat, time
          and a snippet. Words match as prefixes, and each must appear. Narrow it by kinds,
          chats or since and until; widen it with projects. Give an id instead of a query to
          read that entry whole, or a chat to read its history in order, a page at a time,
          from offset.
        TEXT
      end

      def call(arguments, context)
        Request.new(arguments, context).result
      end

      # One call: its arguments made sense of, and its result. Errors in them
      # are Invalid, which the model reads.
      class Request
        Invalid = Class.new(StandardError)
        DAY = /\A\d{4}-\d\d-\d\d\z/
        TIME = /\A(\d{4})-(\d\d)-(\d\d)(?:[T ](\d\d):(\d\d)(?::(\d\d))?)?\s*(Z|[+-]\d\d:?\d\d)?\z/

        attr_reader :arguments, :context

        def initialize(arguments, context)
          @arguments = arguments
          @context = context
        end

        def result
          return show(arguments["id"]) if arguments["id"].present?
          return page(arguments["chat"]) if arguments["chat"].present?
          return "Error: give a query, an entry's id, or a chat to read." if arguments["query"].blank?
          search
        rescue Invalid => e
          "Error: #{e.message}"
        end

        private

        def search
          limit = (arguments["limit"] || LIMIT).to_i.clamp(1, LIMIT)
          hits = HistorySearch.new(arguments["query"], kinds:, chats: chat_scope, since:, before:).hits(limit:)
          return "Nothing matches in #{scope_name}." if hits.empty?
          hits.map { |hit| "#{HistoryEntry.new(kind: hit.kind, record: hit.record).heading(project, zone:)}:\n#{hit.snippet}" }.join("\n\n")
        end

        def show(ref)
          entry = HistoryEntry.find(ref)
          return "Error: there's no #{ref}. An id is a kind and a number, as results give them, such as script:812." unless entry
          "#{entry.heading(project, zone:)}:\n#{entry.text(Rbbot::OUTPUT_LIMIT / 2)}"
        end

        # Entries from offset, for as many as fit on the page, and at least one
        def page(name)
          chat = find_chat(name)
          entries = HistoryEntry.for_chat(chat).select { |entry| kinds.include?(entry.kind) && in_range?(entry.created_at) }
          about = "Chat #{chat.id} (#{chat.slug || "no slug"}), \"#{chat.title_or_default}\", in project #{chat.project.name}"
          return "#{about}, has nothing#{" of those kinds or times" if arguments.values_at("kinds", "since", "until").any?(&:present?)}." if entries.empty?
          first = [arguments["offset"].to_i, 1].max
          raise Invalid, "chat #{chat.id} has #{entries.size} entries, so there's none at offset #{first}." if first > entries.size

          shown = page_of(entries, first)
          last = first + shown.size - 1
          more = (last < entries.size) ? "Entries #{last + 1}–#{entries.size} are next: offset #{last + 1}." : "That's the end of the chat."
          "#{about}: entries #{first}–#{last} of #{entries.size}. Read one whole by its id.\n\n#{shown.join("\n\n")}\n\n#{more}"
        end

        def page_of(entries, first)
          shown = []
          size = 0
          entries.drop(first - 1).each.with_index(first) do |entry, number|
            text = "#{number}. #{entry.heading(chat: false, zone:)}\n#{entry.text(ENTRY_LIMIT)}"
            break if shown.any? && size + text.length > PAGE
            shown << text
            size += text.length
          end
          shown
        end

        def kinds
          kinds = Array(arguments["kinds"]).map(&:to_s).compact_blank
          unknown = kinds - HistorySearch::KINDS
          raise Invalid, "there's no kind #{unknown.first.inspect}: they're #{HistorySearch::KINDS.to_sentence(last_word_connector: " and ")}." if unknown.any?
          kinds.presence || HistorySearch::KINDS
        end

        # The chats searched: those named, in the projects named, or this
        # project's when neither is, or nil for every project's
        def chat_scope
          named = Array(arguments["chats"]).compact_blank
          scope = named.any? ? Chat.where(id: named.map { find_chat(it).id }) : nil
          projects = Array(arguments["projects"]).compact_blank
          return scope if projects == ["all"] || (projects.empty? && scope)
          (scope || Chat.all).where(project_id: projects.any? ? project_ids(projects) : current_project_id)
        end

        def scope_name
          named = Array(arguments["projects"]).compact_blank
          if Array(arguments["chats"]).compact_blank.any? then "those chats"
          elsif named == ["all"] then "any project's chats"
          elsif named.any? then "the chats of #{named.to_sentence}"
          else "this project's chats; projects: [\"all\"] searches every project's"
          end
        end

        def find_chat(name)
          name = name.to_s.strip
          chat = if name == "current" then context.chat
          elsif name.match?(/\A\d+\z/) then Chat.find_by(id: name)
          else Chat.find_by_slug(name)
          end
          chat or raise Invalid, ((name == "current") ? "this isn't a chat." : "there's no chat #{name.inspect}.")
        end

        def project_ids(names)
          names.flat_map do |name|
            ids = Project.where(key: name).ids
            ids = Project.where(id: name).ids if ids.empty? && name.match?(/\A\d+\z/)
            ids.presence or raise Invalid, "there's no project named #{name.inspect}."
          end
        end

        def current_project_id
          project&.id or raise Invalid, "this chat isn't in a project, so give projects or chats."
        end

        # The chat's project, or else the project the context's directory is
        def project
          return @project if defined?(@project)
          @project = context.chat&.project || (Project.find_by(host_id: context.host.id, directory: context.directory) if context.host.respond_to?(:id))
        end

        # The offset of the chat's host, from the time its system prompt gave
        def zone
          @zone ||= begin
            Time.iso8601(context.chat&.environment&.dig("time").to_s).formatted_offset
          rescue ArgumentError
            "+00:00"
          end
        end

        def since = (@since ||= time("since"))

        # until's a date's end, the next day's start
        def before
          @before ||= time("until").then { |time| (time && arguments["until"].to_s.strip.match?(DAY)) ? time + 1.day : time }
        end

        def in_range?(time) = (!since || time >= since) && (!before || time < before)

        def time(name)
          value = arguments[name].to_s.strip.presence or return
          parts = TIME.match(value) or raise Invalid, "#{name} isn't a date or time: give it as 2026-12-01 or 2026-12-01T09:00."
          offset = parts[7] ? parts[7].sub("Z", "+00:00").sub(/(\d\d)(\d\d)\z/, '\1:\2') : zone
          Time.new(*parts.captures.first(6).map(&:to_i), offset)
        rescue ArgumentError
          raise Invalid, "#{name} isn't a date or time: give it as 2026-12-01 or 2026-12-01T09:00."
        end
      end
    end
  end
end
