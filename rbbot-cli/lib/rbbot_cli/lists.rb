module RbbotCli
  # rbbot --list, --list --all and --list-models
  module Lists
    module_function

    def chats(response, terminal, all:)
      chats = nest(response["chats"])
      project = response["project"]
      if chats.empty?
        where = project ? "#{project["key"]} @#{project["machine"]} (#{project["directory"]})" : "any project"
        return "No chats in #{where} yet.#{" rbbot --list --all lists every project's." unless all}"
      end
      headers = ["SLUG", "TITLE", *("PROJECT" if all), "MODEL", "LAST", ""]
      rows = chats.map do |chat|
        place = "#{chat.dig("project", "key")} @#{chat.dig("project", "machine")}"
        [chat["nested"] ? "↳ #{chat["slug"]}" : chat["slug"], chat["title"], *(place if all), chat["model"] || chat["model_name"], ago(chat["last_message_at"] || chat["created_at"]),
          terminal.tty? ? mark(chat["status"]) : chat["status"]]
      end
      table = Table.new(headers, rows, flex: all ? [1, 2, 3] : [1, 2]).render(terminal)
      (terminal.tty? && project) ? "#{terminal.paint("#{project["key"]} @#{project["machine"]}", :dim)}\n#{table}" : table
    end

    # Each agent (a chat another chat's model started) after the chat that
    # started it, when that's listed too, marked as nested
    def nest(chats)
      slugs = chats.map { it["slug"] }
      nested, roots = chats.partition { slugs.include?(it["parent"]) }
      roots.flat_map do |chat|
        [chat, *nested.select { it["parent"] == chat["slug"] }.map { it.merge("nested" => true) }]
      end
    end

    def models(response, terminal)
      models = response["models"]
      return "No models can be picked. Enable one on overbee's Models page." if models.empty?
      rows = models.map do |model|
        [model["default"] ? "*" : "", model["slug"], model["name"], model["server"], tokens(model["context_length"]),
          price(model["input_price"]), price(model["output_price"]), (model["tools"] == false) ? "" : "✓"]
      end
      Table.new(["", "SLUG", "NAME", "SERVER", "CONTEXT", "IN", "OUT", "TOOLS"], rows, flex: [2, 3, 1]).render(terminal)
    end

    # Marked as the dashboard marks them
    def mark(status)
      {"generating" => "●", "waiting" => "?"}.fetch(status, "")
    end

    def ago(time, now: Time.now)
      return "" unless time
      seconds = (now - Time.parse(time)).to_i
      if seconds < 60 then "now"
      elsif seconds < 3600 then "#{seconds / 60}m ago"
      elsif seconds < 86_400 then "#{seconds / 3600}h ago"
      else "#{seconds / 86_400}d ago"
      end
    end

    # As overbee writes them: 262144 is 256k, 1048576 1M
    def tokens(count)
      return "" unless count
      if count >= 1_048_576 && (count % 1_048_576).zero? then "#{count / 1_048_576}M"
      elsif count >= 1_000_000 then "#{(count / 1_000_000.0).round(1).to_s.delete_suffix(".0")}M"
      elsif count >= 1000 && (count % 1024).zero? then "#{count / 1024}k"
      elsif count >= 1000 then "#{(count / 1000.0).round}k"
      else count.to_s
      end
    end

    # Dollars per million tokens
    def price(dollars)
      return "" if dollars.nil?
      return "free" if dollars.zero?
      digits = (dollars >= 1) ? 2 : [2, 2 - Math.log10(dollars).floor].max
      "$#{format("%.#{digits}f", dollars).sub(/\.?0+\z/, "")}"
    end
  end
end
