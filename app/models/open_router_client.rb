# Fetches OpenRouter's catalog, from its documented API, none of which needs
# a key: its providers (GET /providers, with their headquarters), its models
# (GET /models), each model's endpoints (GET /models/:id/endpoints, one
# provider's offer of it, with its price, context length and tool support),
# and which endpoints keep no data (GET /endpoints/zdr). The endpoints take a
# request per model, so they're asked several at a time.
class OpenRouterClient < ModelServerClient
  Catalog = Data.define(:providers, :models, :endpoints, :failures)
  Provider = Data.define(:slug, :name, :headquarters, :datacenters, :privacy_policy_url)
  Model = Data.define(:model_id, :name, :context_length, :input_price, :output_price, :supports_tools)
  # One provider's offer of a model. A provider can have several endpoints
  # for one (quantizations, regions), and pinning its slug may use any of
  # them, so they're taken together: the shortest context, the highest
  # price, of those that take tools when any do.
  Endpoint = Data.define(:model_id, :provider_slug, :context_length, :input_price, :output_price, :quantization, :supports_tools, :zero_retention)

  THREADS = 8

  def initialize(base_url:, api_key: nil)
    super(base_url: base_url, api_key: api_key, kind: "openrouter")
  end

  # Checks the key, which OpenRouter's lists don't need
  def verify
    check_key
    true
  end

  # The whole catalog. Yields how many models' endpoints are fetched, out of
  # how many, as it goes. A model whose endpoints can't be had is counted in
  # failures, and left without providers.
  def catalog(&progress)
    providers = self.providers
    models = catalog_models
    zero_retention = zero_retention_tags
    names = providers.to_h { |provider| [provider.name, provider.slug] }
    endpoints, failures = all_endpoints(models.map(&:model_id), names, zero_retention, &progress)
    Catalog.new(providers: providers, models: models, endpoints: endpoints, failures: failures)
  end

  def providers
    get_json("#{@base_url}/providers").fetch("data", []).filter_map do |provider|
      next unless provider.is_a?(Hash) && provider["slug"].present?
      Provider.new(slug: provider["slug"], name: provider["name"].presence || provider["slug"], headquarters: provider["headquarters"].presence,
        datacenters: Array(provider["datacenters"]), privacy_policy_url: provider["privacy_policy_url"].presence)
    end
  end

  def catalog_models
    data = get_json("#{@base_url}/models")["data"]
    raise Error, "#{@base_url}/models isn't OpenRouter's model list" unless data.is_a?(Array)
    data.filter_map do |model|
      next unless model.is_a?(Hash) && model["id"].present?
      Model.new(model_id: model["id"], name: model["name"].presence, context_length: model["context_length"],
        input_price: price(model.dig("pricing", "prompt")), output_price: price(model.dig("pricing", "completion")),
        supports_tools: Array(model["supported_parameters"]).include?("tools"))
    end
  end

  # A model's endpoints, one per provider. names maps providers' names to
  # their slugs, which an endpoint's tag (slug/variant) may not start with.
  def endpoints(model_id, names = {}, zero_retention = Set.new)
    listed = get_json("#{@base_url}/models/#{model_id}/endpoints").dig("data", "endpoints")
    return [] unless listed.is_a?(Array)
    # A service tier's endpoint (priority, flex) isn't used by its provider's slug alone
    standard = listed.select { |endpoint| endpoint.is_a?(Hash) && endpoint["tag"].present? && endpoint["service_tier"].blank? }
    standard.group_by { |endpoint| names[endpoint["provider_name"]] || endpoint["tag"].split("/").first }.map do |slug, offers|
      with_tools = offers.select { |offer| Array(offer["supported_parameters"]).include?("tools") }
      used = with_tools.presence || offers
      Endpoint.new(model_id: model_id, provider_slug: slug,
        context_length: used.filter_map { |offer| offer["context_length"] }.min,
        input_price: used.filter_map { |offer| price(offer.dig("pricing", "prompt")) }.max,
        output_price: used.filter_map { |offer| price(offer.dig("pricing", "completion")) }.max,
        quantization: used.filter_map { |offer| offer["quantization"].presence unless offer["quantization"] == "unknown" }.uniq.join(", ").presence,
        supports_tools: with_tools.any?,
        zero_retention: used.all? { |offer| zero_retention.include?([model_id, offer["tag"]]) })
    end
  end

  # The [model id, endpoint tag] of each endpoint that keeps no data
  def zero_retention_tags
    get_json("#{@base_url}/endpoints/zdr").fetch("data", []).filter_map do |endpoint|
      [endpoint["model_id"], endpoint["tag"]] if endpoint.is_a?(Hash)
    end.to_set
  rescue Error
    # an extra: without it, no endpoint is known to keep no data
    Set.new
  end

  private

  def all_endpoints(model_ids, names, zero_retention)
    queue = Queue.new.tap { |q| model_ids.each { |id| q << id } }.tap(&:close)
    lock = Mutex.new
    endpoints, failures, done = [], [], 0
    yield 0, model_ids.size if block_given?
    Array.new([THREADS, model_ids.size].min) do
      Thread.new do
        while (model_id = queue.pop)
          found = begin
            endpoints(model_id, names, zero_retention)
          rescue Error
            nil
          end
          lock.synchronize do
            found ? endpoints.concat(found) : failures << model_id
            done += 1
            yield done, model_ids.size if block_given?
          end
        end
      end
    end.each(&:join)
    [endpoints.sort_by { |endpoint| [endpoint.model_id, endpoint.provider_slug] }, failures.sort]
  end

  # A price per token, as a string, in dollars per million tokens. OpenRouter
  # gives -1 for a price that varies.
  def price(value)
    dollars = Float(value, exception: false)
    (dollars * 1_000_000).round(6) if dollars && dollars >= 0
  end
end
