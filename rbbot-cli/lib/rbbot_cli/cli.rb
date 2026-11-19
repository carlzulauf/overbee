module RbbotCli
  # rbbot: parses the options and does what they ask, saying what went
  # wrong, if anything, on stderr
  class CLI
    def initialize(argv, out: $stdout, err: $stderr, credentials: Credentials.new, directory: nil, hostname: Socket.gethostname)
      @argv = argv
      @out = Terminal.new(out)
      @err = err
      @credentials = credentials
      @directory = directory
      @hostname = hostname
    end

    def run
      @options = Options.new(@argv)
      public_send(@options.command)
      0
    rescue Error => e
      @err.puts "rbbot: #{e.message}"
      1
    rescue Interrupt
      130
    end

    def help = @out.puts(@options.help)
    def version = @out.puts("rbbot #{VERSION}")

    def login
      client.check_version!
      Login.new(client, err: @err, machine: @hostname).sign_in!
    end

    def logout
      unless client.token
        @err.puts "Not signed in at #{origin}."
        return
      end
      begin
        client.delete("/api/token")
      rescue Client::HttpError => e
        raise unless e.status == 401
      end
      @credentials.forget(origin)
      @err.puts "Signed out at #{origin}."
    end

    def list
      response = @options.all ? client.get("/api/chats", all: 1) : client.get("/api/chats", here)
      @out.puts Lists.chats(response, @out, all: @options.all)
    end

    def list_models
      @out.puts Lists.models(client.get("/api/models"), @out)
    end

    def system_prompt
      SystemPrompt.new(client, @out, here: here, options: @options).run
    end

    def session
      Session.new(client, options: @options, here: here, out: @out.out, err: @err).run
    end

    private

    def origin = @origin ||= Server.origin(@options.host)

    def client
      @client ||= Client.new(origin, credentials: @credentials, login: nil, err: @err)
    end

    # Where a new chat goes: this machine, or --machine's, and this directory
    def here
      { hostname: @hostname, machine: @options.machine, directory: directory }.compact
    end

    def directory
      @directory ||= File.realpath(Dir.pwd)
    end
  end
end
