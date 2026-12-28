module WebSearch
  # Brave's Search API, with an API key from https://brave.com/search/api/.
  # Calls are spaced a second apart, the lowest plan's rate.
  class Brave
    URL = "https://api.search.brave.com/res/v1/web/search"
    FRESHNESS = {"day" => "pd", "week" => "pw", "month" => "pm", "year" => "py"}
    MOST = 20
    # Brave pages by offset, in pages of count, up to the tenth
    LAST_PAGE = 10
    SPACING = 1.0

    @lock = Mutex.new
    @last = nil

    class << self
      # Waits until a second has passed since the last call
      def spaced
        @lock.synchronize do
          wait = @last && (@last + SPACING - Process.clock_gettime(Process::CLOCK_MONOTONIC))
          sleep(wait) if wait&.positive?
          @last = Process.clock_gettime(Process::CLOCK_MONOTONIC)
        end
        yield
      end
    end

    def initialize(api_key)
      @api_key = api_key
    end

    def name = "Brave"

    # With its key it's ready: checking would spend a query
    def available? = @api_key.present?

    def search(query, count: 8, freshness: nil, page: 1)
      params = {q: query, count: count.clamp(1, MOST), offset: page.clamp(1, LAST_PAGE) - 1, freshness: FRESHNESS[freshness]}.compact
      response = self.class.spaced { connection.get(URL, params) }
      results(response)
    rescue Faraday::Error => e
      raise Error, "couldn't reach Brave (#{e.message})"
    end

    private

    def connection
      Faraday.new(headers: {"Accept" => "application/json", "X-Subscription-Token" => @api_key.to_s}) do |faraday|
        faraday.options.open_timeout = 5
        faraday.options.timeout = 15
      end
    end

    def results(response)
      case response.status
      when 200 then nil
      when 401, 403 then raise KeyRejected, "Brave turned the API key away (#{response.status}#{detail(response)})"
      when 422 then raise((detail(response) =~ /token|subscription/i) ? KeyRejected : Error, "Brave refused the search (422#{detail(response)})")
      when 429 then raise Error, "Brave's rate limit or monthly quota was reached (429#{detail(response)})"
      else raise Error, "Brave answered #{response.status}#{detail(response)}"
      end
      JSON.parse(response.body).dig("web", "results").to_a.map do |result|
        snippets = [result["description"], *result["extra_snippets"]].map { WebSearch.plain(it) }.compact_blank.uniq
        Result.new(title: WebSearch.plain(result["title"]), url: result["url"], snippet: snippets.join(" … "), age: result["age"].presence)
      end
    rescue JSON::ParserError
      raise Error, "Brave's answer wasn't JSON"
    end

    # What Brave said was wrong, from its error's detail
    def detail(response)
      error = JSON.parse(response.body.to_s)["error"]
      message = error.is_a?(Hash) && (error["detail"] || error["code"])
      message.present? ? ": #{message.to_s.truncate(200)}" : ""
    rescue JSON::ParserError
      ""
    end
  end
end
