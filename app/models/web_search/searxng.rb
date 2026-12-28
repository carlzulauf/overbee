module WebSearch
  # A SearXNG instance's JSON API, at the URL set up in Settings: a
  # metasearch engine, best run on overbee's own machine, which needs no API
  # key. JSON has to be among its search.formats in settings.yml. Whether
  # it's answering is checked at its /healthz, which is remembered for a
  # minute, as the tools offered are worked out for every reply.
  class Searxng
    TIME_RANGES = %w[day week month year]
    HEALTH_FOR = 60

    @health = {}
    @lock = Mutex.new

    class << self
      # Whether the instance at url answered its health check, checked at
      # most once a minute
      def healthy?(url)
        now = Process.clock_gettime(Process::CLOCK_MONOTONIC)
        known = @lock.synchronize { @health[url] }
        return known[:ok] if known && now - known[:at] < HEALTH_FOR
        ok = check(url)
        @lock.synchronize { @health[url] = {ok:, at: now} }
        ok
      end

      def forget_health = @lock.synchronize { @health.clear }

      private

      def check(url)
        Faraday.new(url:) { it.options.open_timeout = it.options.timeout = 2 }.get("healthz").success?
      rescue Faraday::Error
        false
      end
    end

    attr_reader :base_url

    def initialize(base_url)
      @base_url = base_url.to_s.chomp("/")
    end

    def name = "SearXNG"

    def available? = base_url.present? && self.class.healthy?(base_url)

    def search(query, count: 8, freshness: nil, page: 1)
      params = {q: query, format: "json", pageno: page.clamp(1, 10), time_range: freshness.presence_in(TIME_RANGES)}.compact
      response = connection.get("search", params)
      if response.status == 403
        raise Error, "SearXNG at #{base_url} refused JSON: add json to search.formats in its settings.yml"
      end
      raise Error, "SearXNG at #{base_url} answered #{response.status}" unless response.success?
      results(JSON.parse(response.body), count)
    rescue JSON::ParserError
      raise Error, "SearXNG's answer wasn't JSON"
    rescue Faraday::Error => e
      raise Error, "couldn't reach SearXNG at #{base_url} (#{e.message})"
    end

    private

    def connection
      Faraday.new(url: "#{base_url}/", headers: {"Accept" => "application/json"}) do |faraday|
        faraday.options.open_timeout = 5
        faraday.options.timeout = 20
      end
    end

    def results(data, count)
      data["results"].to_a.uniq { it["url"] }.first(count).map do |result|
        Result.new(title: WebSearch.plain(result["title"]), url: result["url"], snippet: WebSearch.plain(result["content"]),
          age: published(result["publishedDate"]))
      end
    end

    def published(date)
      Time.zone.parse(date.to_s)&.to_date&.iso8601 if date.present?
    rescue ArgumentError
      nil
    end
  end
end
