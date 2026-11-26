require "ipaddr"

module Middleware
  # Answers only requests from this machine, straight to it: the native
  # environment has no sign in (see Overbee.open?), so anything that came
  # from elsewhere, or through a proxy, is turned away, however it's bound.
  class LoopbackOnly
    FORWARDED = %w(HTTP_FORWARDED HTTP_X_FORWARDED_FOR HTTP_X_FORWARDED_HOST HTTP_X_REAL_IP)

    def initialize(app)
      @app = app
    end

    def call(env)
      return @app.call(env) if self.class.local?(env)
      [403, { "content-type" => "text/plain" }, ["This overbee has no sign in, so it only answers this machine.\n"]]
    end

    def self.local?(env)
      address = IPAddr.new(env["REMOTE_ADDR"].to_s)
      address.loopback? && FORWARDED.none? { env.key?(it) }
    rescue IPAddr::Error
      false
    end
  end
end
