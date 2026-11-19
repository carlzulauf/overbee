require "uri"

module RbbotCli
  # Which overbee: --host, or else RBBOT_HOST, or else overbee.mrks.io. A
  # URL, or a host and port alone, taken as https://.
  module Server
    DEFAULT = "https://overbee.mrks.io"

    # Its origin, as credentials are kept by: scheme, host and any port
    def self.origin(host = nil, env: ENV)
      text = [host, env["RBBOT_HOST"], DEFAULT].find { !it.to_s.strip.empty? }.to_s.strip
      text = "https://#{text}" unless text.match?(%r{\A[a-z][a-z0-9+.-]*://}i)
      uri = URI(text)
      raise Error, "--host takes an http or https URL, or a host: #{host}" unless %w[http https].include?(uri.scheme) && uri.host
      port = (uri.port == uri.default_port) ? "" : ":#{uri.port}"
      "#{uri.scheme}://#{uri.host.downcase}#{port}"
    rescue URI::InvalidURIError
      raise Error, "--host takes an http or https URL, or a host: #{host}"
    end
  end
end
