require "open3"
require "tempfile"

module Rbbot
  # A unified diff of two strings, from diff(1), for autocorrections and edits
  module Diff
    def self.unified(before, after, path)
      return "" if before == after
      Tempfile.create("before") do |old|
        Tempfile.create("after") do |new|
          old.write(before)
          new.write(after)
          [old, new].each(&:flush)
          output, = Open3.capture2("diff", "-u", "--label", "a/#{path}", "--label", "b/#{path}", old.path, new.path)
          output
        end
      end
    end
  end
end
