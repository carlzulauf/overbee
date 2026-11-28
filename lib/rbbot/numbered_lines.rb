# Plain Ruby, with nothing from overbee or its gems: read_file's script,
# which runs on a host, carries this file's source (see ReadFile::SCRIPT),
# and read_attachment uses it in overbee.
module Rbbot
  # Lines of a file as read_file shows them, each numbered, a long one cut
  module NumberedLines
    LINE_LIMIT = 2000

    module_function

    # The lines from first, limit of them, from an enumerable of lines, as
    # text, saying where to read on when there are more
    def format(lines, first, limit)
      lines = lines.each_with_index.lazy.drop(first - 1).first(limit + 1).map { |line, index| [line, index + 1] }
      out = lines.first(limit).map do |line, number|
        line = line.chomp.scrub
        line = "#{line[0, LINE_LIMIT]} [… #{line.length - LINE_LIMIT} characters cut]" if line.length > LINE_LIMIT
        Kernel.format("%6d\t%s\n", number, line)
      end
      out << "[… more lines follow; read on from offset #{lines.last[1]}]\n" if lines.size > limit
      out << "[the file has no lines there]\n" if lines.empty?
      out.join
    end
  end
end
