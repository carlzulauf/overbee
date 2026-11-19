require "time"

module RbbotCli
  # The CLI's tokens, one for each overbee it's signed in at, by origin, in
  # ~/.config/rbbot/credentials.json, readable by me alone
  class Credentials
    def initialize(path = File.join(RbbotCli.config_dir, "credentials.json"))
      @path = path
    end

    def token(origin) = all.dig(origin, "token")

    def save(origin, token, machine:)
      write(all.merge(origin => { "token" => token, "machine" => machine, "created_at" => Time.now.utc.iso8601 }))
    end

    def forget(origin)
      write(all.except(origin))
    end

    def all
      File.exist?(@path) ? JSON.parse(File.read(@path)) : {}
    rescue JSON::ParserError
      raise Error, "#{@path} isn't JSON. Fix it, or remove it and sign in again."
    end

    private

    def write(credentials)
      FileUtils.mkdir_p(File.dirname(@path), mode: 0o700)
      temporary = "#{@path}.#{Process.pid}"
      File.open(temporary, File::WRONLY | File::CREAT | File::TRUNC, 0o600) { it.write(JSON.pretty_generate(credentials) + "\n") }
      File.rename(temporary, @path)
    end
  end
end
