module Compaction
  # A conversation too big for the summarizer even from the records (see
  # ChatReply#compact), summarized in pieces: runs of its messages, each as
  # ClaudeHistory gives them, cut, that fit the model's length with the
  # summary so far before them and the prompt after them. A message too big
  # alone is cut to fit. Each piece's summary is the next one's summary so
  # far, and the last is the compaction's, with the title written after it.
  #
  # The model's asked by the block given to #summarize, which returns its
  # answer. A piece that still overflows, as a token's often fewer than
  # CHARS_PER_TOKEN characters, is tried again at half the size, RETRIES
  # times, before the error's raised.
  class Pieces
    RETRIES = 3

    attr_reader :asked

    # length is the model's, in tokens, and instructions mine, for the
    # summary
    def initialize(messages, length:, instructions: nil)
      @texts = ClaudeHistory.new(messages, content_edge: ClaudeHistory::CONTENT_EDGE).texts
      @prompt = Compaction.prompt(instructions)
      reserve = [LlmModel::COMPACTION_RESERVE, length / 4].min
      @characters = (length - reserve) * LlmModel::CHARS_PER_TOKEN
      @asked = 0
    end

    # The last piece's summary. overflow is the errors that mean a piece
    # was too big.
    def summarize(overflow:)
      summary = nil
      share = 1.0
      index = 0
      tries = 0
      while index < @texts.size
        texts, taken = piece(index, summary, share)
        begin
          @asked += 1
          answer = yield(request(texts, summary, index.zero?))
        rescue *overflow
          raise if (tries += 1) > RETRIES
          share /= 2
          Rails.logger.info "[rbbot] a piece of a compaction overflowed, so it's tried again at #{(share * 100).round}% of the size"
          next
        end
        summary = answer
        index += taken
      end
      summary
    end

    private

    # The texts from index on that fit, with the summary so far, the
    # prompt and room for the lead, and how many of the messages they are
    def piece(index, summary, share)
      room = (@characters * share).floor - @prompt.length - summary.to_s.length - 500
      room = [room, 1_000].max
      texts = []
      size = 0
      @texts[index..].each do |text|
        break if texts.any? && size + text.length + 2 > room
        texts << ((text.length > room) ? ClaudeHistory.cut(text, room / 2 - 100) : text)
        size += texts.last.length + 2
      end
      [texts, texts.size]
    end

    def request(texts, summary, first)
      summary_so_far, = Compaction.split_title(summary) if summary
      parts = [
        (Compaction.context(summary_so_far) if summary_so_far),
        ClaudeHistory.wrap(first ? "previous_conversation" : "conversation_continued", texts),
        @prompt
      ]
      parts.compact.join("\n\n")
    end
  end
end
