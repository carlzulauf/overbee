module Rbbot
  module Tools
    # A file's lines, numbered, read by Ruby on the chat's host
    class ReadFile < Tool
      LIMIT = 2000

      SCRIPT = <<~'RUBY'
        require "json"

        args = JSON.parse(DATA.read)
        path = File.expand_path(args.fetch("path"))
        first = [args.fetch("offset").to_i, 1].max
        limit = args.fetch("limit")

        # A NUL early on means a binary file, an image say, which as lines
        # would only be noise to the model
        begin
          if File.open(path, "rb") { |file| file.read(8192) }.to_s.include?("\0")
            abort "#{args.fetch("path")} is a binary file, not text, so read_file can't show it"
          end
          lines = File.foreach(path).with_index(1).lazy.drop(first - 1).first(limit + 1)
        rescue SystemCallError => e
          abort e.message
        end

        lines.first(limit).each do |line, number|
          line = line.chomp.scrub
          line = "#{line[0, 2000]} [… #{line.length - 2000} characters cut]" if line.length > 2000
          puts format("%6d\t%s", number, line)
        end
        puts "[… more lines follow; read on from offset #{lines.last[1]}]" if lines.size > limit
        puts "[the file has no lines there]" if lines.empty?
      RUBY

      description <<~TEXT.squish
        Reads a text file on the host, relative to the project's directory, and returns
        its lines, each numbered. It can't read binary files, such as images. Reads #{LIMIT} lines at most, from offset (the first
        line's number, 1 by default), or limit lines.
      TEXT
      parameters properties: {
        path: {type: "string", description: "The file's path, relative to the project's directory or absolute"},
        offset: {type: "integer", description: "The number of the first line to read"},
        limit: {type: "integer", description: "How many lines to read, at most #{LIMIT}"}
      }, required: %w[path]

      def call(arguments, context)
        limit = arguments["limit"].to_i.clamp(1, LIMIT) if arguments["limit"]
        data = {path: arguments["path"], offset: arguments["offset"] || 1, limit: limit || LIMIT}
        script = context.run_ruby(Rbbot.with_data(SCRIPT, data), tool: name, lint: false, approve: false)
        return "Error: #{script.stderr.presence&.strip || script.status}" unless script.success?
        Rbbot.truncate(script.stdout, Rbbot::OUTPUT_LIMIT * 2)
      end
    end
  end
end
