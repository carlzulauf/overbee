# rbbot, a project chat whose models work by writing Ruby (see doc/completed/rbbot.md).
# This is its engine: linting and running scripts on hosts, recording them as
# Scripts, its tools and skills, and the environment probe. The chat itself,
# its models and its loop, are built on top of Rbbot::Context and
# Rbbot::Tools.
module Rbbot
  # How much of a script's output the model gets back, in characters
  OUTPUT_LIMIT = 20_000

  # A script of overbee's own with data for it after __END__, where it reads
  # it as DATA. The script stays fixed, and readable in its record, whatever
  # the data.
  def self.with_data(source, data)
    "#{source.chomp}\n__END__\n#{data.to_json}\n"
  end

  # Text cut to limit characters, keeping its start and end, which is where a
  # script's output usually says what happened
  def self.truncate(text, limit = OUTPUT_LIMIT)
    text = text.to_s
    return text if text.length <= limit
    half = limit / 2
    "#{text[0, half]}\n[… #{text.length - limit} characters cut; the full output is kept …]\n#{text[-half..]}"
  end
end
