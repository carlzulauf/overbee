require "net/http"

# JSON over HTTP to a sign-in provider, for its clients
class ProviderClient
  Result = Struct.new(:status, :body) do
    # the provider couldn't be reached, or failed, so access is unknown
    def unavailable?
      status == 0 || status >= 500
    end
  end

  def self.post_form(url, form, basic_auth: nil)
    return Result.new(0, {"error" => "discovery_failed"}) unless url
    request = Net::HTTP::Post.new(URI(url))
    request.basic_auth(*basic_auth) if basic_auth
    request.set_form_data(form)
    send_request(request)
  end

  def self.get_json(uri, headers = {})
    send_request(Net::HTTP::Get.new(uri, headers))
  end

  def self.send_request(request)
    uri = request.uri
    response = Net::HTTP.start(uri.host, uri.port, use_ssl: uri.scheme == "https", open_timeout: 5, read_timeout: 5) { |http| http.request(request) }
    body = begin
      JSON.parse(response.body)
    rescue
      {}
    end
    Result.new(response.code.to_i, body)
  # status 0: the provider couldn't be reached (refused, timed out, TLS...)
  rescue => e
    Result.new(0, {"error" => e.class.name})
  end
end
