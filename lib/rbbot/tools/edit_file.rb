module Rbbot
  module Tools
    # Replaces an exact string in a file on the chat's host, or creates one.
    # The file is read there, the edit made here and shown as a diff for
    # approval, and then written there, unless it changed in between.
    class EditFile < Tool
      # Run as HostCalls, so what else the host prints is left out
      READ = <<~'RUBY'
        require "digest"

        path = File.expand_path(RBBOT_DATA.fetch("path"))
        abort "#{path} is a directory" if File.directory?(path)
        content = File.exist?(path) ? File.binread(path) : nil
        if content && !content.dup.force_encoding(Encoding::UTF_8).valid_encoding?
          abort "#{path} isn't a UTF-8 text file"
        end

        rbbot_result(
          path: path,
          content: content&.force_encoding(Encoding::UTF_8),
          sha256: content && Digest::SHA256.hexdigest(content)
        )
      RUBY

      WRITE = <<~'RUBY'
        require "digest"
        require "fileutils"

        args = RBBOT_DATA
        path = args.fetch("path")
        current = File.exist?(path) ? Digest::SHA256.file(path).hexdigest : nil
        abort "#{path} changed since it was read, so it wasn't written" unless current == args.fetch("sha256")

        FileUtils.mkdir_p(File.dirname(path))
        File.binwrite(path, args.fetch("content"))
        puts "Wrote #{path}"
      RUBY

      description <<~TEXT.squish
        Edits a text file on the host, relative to the project's directory: replaces
        old_string, which must occur exactly once in the file, with new_string. Include
        enough surrounding lines in old_string to make it unique, and match the file
        exactly, whitespace included. To create a file, leave out old_string, and
        new_string is its content; a file that exists isn't overwritten that way.
        Returns the diff. The edit may need approval, and may be declined.
      TEXT
      parameters properties: {
        path: {type: "string", description: "The file's path, relative to the project's directory or absolute"},
        old_string: {type: "string", description: "The exact text to replace. Leave it out to create a file."},
        new_string: {type: "string", description: "The text to replace it with, or the new file's content"}
      }, required: %w[path new_string]

      def call(arguments, context)
        reading = HostCall.new(READ, path: arguments["path"])
        read = context.run_ruby(reading.source, tool: name, lint: false, approve: false)
        return "Error: #{read.stderr.presence&.strip || read.status}" unless read.success?
        file = reading.result(read.stdout)

        content, error = edited(file["content"], arguments["old_string"], arguments["new_string"])
        return "Error: #{error}" if error
        diff = Diff.unified(file["content"].to_s, content, arguments["path"])
        return "The edit changes nothing." if diff.empty? && file["content"]

        decision = context.request_approval(:edit, path: file["path"], diff:)
        return "The edit wasn't made: #{(decision.reason || "declined").chomp(".")}." unless decision.approved?

        data = {path: file["path"], content:, sha256: file["sha256"]}
        write = context.run_ruby(HostCall.new(WRITE, data).source, tool: name, lint: false, approve: false)
        return "Error: #{write.stderr.presence&.strip || write.status}" unless write.success?
        diff.presence || "Created #{arguments["path"]}, empty."
      rescue HostCall::Error => e
        "Error: #{e.message}"
      end

      private

      # The new content, or nil and why the edit can't be made
      def edited(content, old_string, new_string)
        if old_string.to_s.empty?
          return [new_string] unless content
          return [nil, "the file exists. Give old_string to edit it."]
        end
        return [nil, "the file doesn't exist."] unless content

        case content.scan(old_string).size
        when 1 then [content.sub(old_string) { new_string }]
        when 0 then [nil, "old_string isn't in the file. Read it again, and match it exactly."]
        else [nil, "old_string occurs more than once. Include more of the lines around it, to pick one."]
        end
      end
    end
  end
end
