module Markdown
  # Whose media the chat loads by itself (see TrustedMediaHost): a host
  # without a dot (on the tailnet or the local network), a .local one, and
  # the trusted domains and their subdomains. Anything else waits for a click.
  #
  # A host is only trusted when it's plainly a name, as the browser will
  # read it too: never an IP address, which a browser takes from a bare
  # number (http://3232235777 is 192.168.1.1, with no dot to show it), and
  # never percent-escaped, which a browser decodes into dots.
  Trust = Data.define(:domains)

  class Trust
    NAME = /\A[a-z0-9.-]+\z/
    # The last label a browser would read as an IPv4 number
    NUMBER = /\A(?:\d+|0x\h*)\z/

    def self.none = new(domains: [])

    def trusted?(url)
      host = Media.web_uri(url)&.host&.downcase&.delete_suffix(".")
      return false unless host&.match?(NAME) && !host.split(".").last.to_s.match?(NUMBER)
      return true unless host.include?(".")
      return true if host.end_with?(".local")
      domains.any? { host == it || host.end_with?(".#{it}") }
    end
  end
end
