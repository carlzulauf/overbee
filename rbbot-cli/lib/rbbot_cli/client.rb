require "net/http"

module RbbotCli
  # overbee's API, as JSON, on the token kept for the origin. A first
  # request with no token, or one the server turns away, signs in first
  # (see Login), then goes again. An overbee with no sign in (development,
  # or the desktop app's native one) says so in /api, and is asked without
  # a token, as it takes anyone.
  class Client
    class HttpError < Error
      attr_reader :status

      def initialize(message, status)
        super(message)
        @status = status
      end
    end

    OPEN_TIMEOUT = 10
    READ_TIMEOUT = 60

    attr_reader :origin, :credentials

    def initialize(origin, credentials: Credentials.new, login: nil, err: $stderr)
      @origin = origin
      @credentials = credentials
      @login = login || Login.new(self, err: err)
      @checked = false
    end

    def get(path, params = {}) = request(Net::HTTP::Get, path, params)
    def post(path, body = {}) = request(Net::HTTP::Post, path, body)
    def patch(path, body = {}) = request(Net::HTTP::Patch, path, body)
    def delete(path) = request(Net::HTTP::Delete, path)

    def token = credentials.token(origin)

    # Without a token, as signing in and the version check are
    def anonymous(method, path, body = nil)
      send_request(method, path, body, token: nil)
    end

    # Whether the overbee has no sign in, which check_version! finds out
    def open? = @open

    # The token to send: none to an overbee with no sign in
    def token_to_send = open? ? nil : token

    # The API's version and the oldest CLI it takes, checked once
    def check_version!
      return if @checked
      info = anonymous(Net::HTTP::Get, "/api")
      @open = info["sign_in"] == false
      if info["api"] != API
        raise Error, "This overbee speaks API #{info["api"]}, and this rbbot (#{VERSION}) speaks #{API}. Update #{(info["api"].to_i > API) ? "rbbot" : "overbee"}."
      end
      if Gem::Version.new(VERSION) < Gem::Version.new(info["min_cli"].to_s)
        raise Error, "This rbbot (#{VERSION}) is too old for this overbee, which takes #{info["min_cli"]} or newer. Update it."
      end
      @checked = true
    end

    private

    def request(method, path, body = nil)
      check_version!
      @login.sign_in! unless token || open?
      send_request(method, path, body, token: token_to_send)
    rescue HttpError => e
      raise unless e.status == 401 && @login.interactive?
      @login.sign_in!(again: true)
      send_request(method, path, body, token: token)
    end

    def send_request(method, path, body, token:)
      uri = URI("#{origin}#{path}")
      if method == Net::HTTP::Get && body.is_a?(Hash) && body.any?
        uri.query = URI.encode_www_form(body.compact)
        body = nil
      end
      request = method.new(uri)
      request["Accept"] = "application/json"
      request["X-Rbbot-Version"] = VERSION
      request["Authorization"] = "Bearer #{token}" if token
      if body
        request["Content-Type"] = "application/json"
        request.body = JSON.generate(body)
      end
      response = Net::HTTP.start(uri.host, uri.port, use_ssl: uri.scheme == "https", open_timeout: OPEN_TIMEOUT, read_timeout: READ_TIMEOUT) do |http|
        http.request(request)
      end
      parse(response)
    rescue SocketError, SystemCallError, Net::OpenTimeout, Net::ReadTimeout, OpenSSL::SSL::SSLError, IOError => e
      raise Error, "Couldn't reach #{origin}: #{e.message}"
    end

    def parse(response)
      json = begin
        JSON.parse(response.body.to_s) unless response.body.to_s.empty?
      rescue JSON::ParserError
        nil
      end
      return json || {} if response.is_a?(Net::HTTPSuccess)
      message = json.is_a?(Hash) && json["error"] || "#{origin} answered #{response.code} #{response.message}"
      raise HttpError.new(message, response.code.to_i)
    end
  end
end
