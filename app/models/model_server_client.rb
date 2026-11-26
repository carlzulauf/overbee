require "net/http"

# Asks a model server which models it has: GET {base_url}/models, which every
# OpenAI-compatible API answers, plus what Ollama's native API says about
# context lengths. Raises Error, with a message for people, when the list
# can't be had.
class ModelServerClient
  class Error < StandardError; end

  # What's known of one model. context_length is the length the server will
  # use, max_context_length the most the model takes. Either may be nil.
  Listing = Data.define(:id, :name, :context_length, :max_context_length, :supports_tools)

  OPEN_TIMEOUT = 3
  READ_TIMEOUT = 15

  # "ollama", "openrouter" or "openai", for a base URL: OpenRouter by its
  # host, and Ollama by its native API answering beside the OpenAI one
  def self.detect_kind(base_url)
    uri = URI(base_url)
    return "openrouter" if uri.host.to_s.end_with?("openrouter.ai")
    version = new(base_url: base_url).ollama_version
    version ? "ollama" : "openai"
  rescue URI::InvalidURIError
    "openai"
  end

  # Ollama's OpenAI API is under /v1, beside its native /api
  def self.ollama_root(base_url)
    base_url.sub(%r{/v1/?\z}, "")
  end

  def initialize(base_url:, api_key: nil, kind: "openai")
    @base_url, @api_key, @kind = base_url.to_s.chomp("/"), api_key.presence, kind
  end

  def models
    check_key if @kind == "openrouter" && @api_key
    data = get_json("#{@base_url}/models")["data"]
    raise Error, "#{@base_url}/models isn't an OpenAI-compatible model list" unless data.is_a?(Array)
    listings = data.filter_map { |model| listing(model) if model.is_a?(Hash) && model["id"].present? }
    (@kind == "ollama") ? with_ollama_lengths(listings) : listings
  end

  # The version from Ollama's native API, or nil when it isn't one
  def ollama_version
    get_json("#{self.class.ollama_root(@base_url)}/api/version", timeout: 3)["version"]
  rescue Error
    nil
  end

  private

  def listing(model)
    tools = model["supported_parameters"]&.include?("tools")
    Listing.new(id: model["id"], name: (model["name"] if model["name"] != model["id"]),
      context_length: model["context_length"], max_context_length: nil, supports_tools: tools)
  end

  # Ollama's OpenAI list says nothing of context. The length it uses is the
  # one it's configured for, not the model's maximum: /api/ps gives it for a
  # loaded model, and a Modelfile's num_ctx (from /api/show) for any. With
  # neither, it's left unknown (OLLAMA_CONTEXT_LENGTH can't be asked for), and
  # the maximum, from /api/tags, is kept beside it as a hint.
  def with_ollama_lengths(listings)
    root = self.class.ollama_root(@base_url)
    loaded = native(root, "/api/ps").fetch("models", []).to_h { |model| [model["name"], model["context_length"]] }
    tags = native(root, "/api/tags").fetch("models", []).index_by { |model| model["name"] }
    listings.map do |listing|
      tag = tags[listing.id] || {}
      listing.with(
        context_length: loaded[listing.id] || num_ctx(root, listing.id),
        max_context_length: tag.dig("details", "context_length"),
        supports_tools: tag["capabilities"]&.include?("tools")
      )
    end
  end

  def num_ctx(root, model)
    parameters = native(root, "/api/show", model: model)["parameters"].to_s
    parameters[/^num_ctx\s+(\d+)/, 1]&.to_i
  end

  # Native API answers are extras, so a failure only leaves them out
  def native(root, path, **body)
    get_json("#{root}#{path}", body: body.presence, timeout: 5)
  rescue Error
    {}
  end

  # OpenRouter lists its models to anyone, so a key is checked on its own
  def check_key
    get_json("#{@base_url}/key")
  end

  def get_json(url, body: nil, timeout: READ_TIMEOUT)
    uri = URI(url)
    request = body ? Net::HTTP::Post.new(uri, "Content-Type" => "application/json") : Net::HTTP::Get.new(uri)
    request.body = body.to_json if body
    request["Authorization"] = "Bearer #{@api_key}" if @api_key
    response = Net::HTTP.start(uri.host, uri.port, use_ssl: uri.scheme == "https",
      open_timeout: OPEN_TIMEOUT, read_timeout: timeout) { |http| http.request(request) }
    case response
    when Net::HTTPUnauthorized, Net::HTTPForbidden then raise Error, "#{uri.host} rejected the API key"
    when Net::HTTPSuccess then parse(response, url)
    when Net::HTTPNotFound then raise Error, "#{url} wasn't found. Is the base URL right?"
    else raise Error, "#{url} answered #{response.code} #{response.message}".strip
    end
  rescue Net::OpenTimeout, Net::ReadTimeout
    raise Error, "#{uri.host} didn't answer in time"
  rescue SocketError
    raise Error, "Couldn't find #{uri.host}"
  rescue SystemCallError, OpenSSL::SSL::SSLError, IOError => e
    # Net::HTTP buries "Connection refused" in a sentence of its own
    reason = e.is_a?(SystemCallError) ? SystemCallError.new(nil, e.errno).message.downcase : e.message
    raise Error, "Couldn't reach #{uri.host}: #{reason}"
  rescue URI::InvalidURIError, ArgumentError
    raise Error, "#{url} isn't a URL"
  end

  def parse(response, url)
    JSON.parse(response.body).then { |json| json.is_a?(Hash) ? json : {} }
  rescue JSON::ParserError
    raise Error, "#{url} didn't answer with JSON"
  end
end
