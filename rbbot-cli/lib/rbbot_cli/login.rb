module RbbotCli
  # Signing in by approving the CLI in the browser (overbee's CliLogin): the
  # CLI starts a login, shows its code and the page to approve it at, and
  # polls until it's given a token, which is kept for the origin
  class Login
    def initialize(client, err: $stderr, sleeper: ->(seconds) { sleep(seconds) }, machine: Socket.gethostname)
      @client = client
      @err = Terminal.new(err)
      @sleeper = sleeper
      @machine = machine
    end

    # Signing in needs someone at a terminal to open the page
    def interactive? = @err.tty? || ENV["RBBOT_LOGIN"] == "1"

    def sign_in!(again: false)
      raise Error, "Not signed in at #{@client.origin}. Run rbbot --login in a terminal." unless interactive?
      @client.check_version!
      login = @client.anonymous(Net::HTTP::Post, "/cli/logins", { machine: @machine })
      @err.puts(again ? "#{@client.origin} turned the token away, so sign in again." : "Sign in rbbot at #{@client.origin}:")
      @err.puts "  Open #{@err.link(@err.paint(login["url"], :underline), login["url"])}"
      @err.puts "  and check it shows #{@err.paint(login["code"], :bold)}"
      deadline = Time.now + login["expires_in"].to_i
      while Time.now < deadline
        @sleeper.call(login["interval"] || 2)
        result = poll(login["secret"])
        next unless result
        @client.credentials.save(@client.origin, result, machine: @machine)
        @err.puts @err.paint("Signed in.", :green)
        return result
      end
      raise Error, "The sign-in expired. Run rbbot --login again."
    end

    private

    # The token, or nil while it waits
    def poll(secret)
      response = @client.anonymous(Net::HTTP::Post, "/cli/logins/token", { secret: secret })
      response["token"]
    rescue Client::HttpError => e
      raise Error, e.message if e.status == 410
      raise
    end
  end
end
