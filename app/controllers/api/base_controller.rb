# The rbbot CLI's API, as JSON (see doc/completed/rbbot-cli.md): signed in by a
# CliToken as a bearer and nothing else, so no cookie is read and there's
# nothing for CSRF to protect. Each action calls what the web's controllers
# call. Errors are {"error": "..."}, saying what to do about them.
#
# The CLI sends its version as X-Rbbot-Version. One older than MIN_CLI is
# told to update rather than half working.
module Api
  class BaseController < ActionController::API
    VERSION = 1
    MIN_CLI = "0.1.0"

    class Error < StandardError
      attr_reader :status

      def initialize(message, status = :unprocessable_content)
        super(message)
        @status = status
      end
    end

    before_action :check_cli_version
    before_action :authenticate!

    rescue_from(Error) { |error| render_error(error.message, error.status) }
    rescue_from(ActionController::ParameterMissing) { |error| render_error(error.message, :bad_request) }
    rescue_from(ActiveRecord::RecordInvalid) { |error| render_error(error.record.errors.full_messages.to_sentence, :unprocessable_content) }
    rescue_from(Chat::CompactionError) { |error| render_error(error.message, :conflict) }

    private

    attr_reader :current_user

    def authenticate!
      token = request.authorization.to_s[/\ABearer (\S+)\z/, 1]
      # no sign in where there's none for the web either
      return @current_user = Overbee.local_user if token.nil? && Overbee.open?
      @current_token = CliToken.authenticate(token)
      return render_error("Not signed in. Run rbbot --login.", :unauthorized) unless @current_token
      @current_user = @current_token.user
    end

    def check_cli_version
      version = request.headers["X-Rbbot-Version"].presence or return
      if Gem::Version.correct?(version) && Gem::Version.new(version) < Gem::Version.new(MIN_CLI)
        render_error("This rbbot (#{version}) is too old for this overbee, which takes #{MIN_CLI} or newer. Update it.", :upgrade_required)
      end
    end

    def render_error(message, status)
      render json: {error: message}, status: status
    end

    def log_activity(action, **details)
      fields = details.map { |key, value| "#{key}=#{value}" }.join(" ")
      Rails.logger.info "[overbee] cli #{action} user=#{current_user.display_name.inspect} machine=#{@current_token&.machine.inspect} #{fields}"
    end

    # The machine a session's on: --machine's, or else the CLI's own
    def find_host
      Host.ensure_this_machine!
      if (name = params[:machine].presence)
        Host.enabled.find_by("lower(name) = ?", name.to_s.downcase) or
          raise Error.new("There's no machine #{name} in overbee. It knows #{Host.enabled.map(&:name).to_sentence}.", :not_found)
      else
        hostname = params[:hostname].to_s
        Host.for_cli(hostname) or
          raise Error.new("Overbee doesn't know this machine (#{hostname}). It knows #{Host.enabled.map(&:name).to_sentence}; add it on the dashboard, or pick one with --machine.", :not_found)
      end
    end

    # The project of the directory a session's started in, on its machine
    def find_project(host = find_host)
      directory = params[:directory].to_s
      raise Error.new("No directory was given.", :bad_request) unless directory.start_with?("/")
      HostProjects.for(host).for_directory(directory)
    end

    def find_chat
      slug = params[:chat_slug] || params[:slug]
      @chat = Chat.includes(project: :host).find_by_slug(slug) or raise Error.new(unknown_chat(slug), :not_found)
    end

    def unknown_chat(slug)
      nearest = DidYouMean::SpellChecker.new(dictionary: Chat.active.where.not(slug: nil).pluck(:slug)).correct(slug.to_s).first(3)
      ["There's no chat #{slug}.", ("Did you mean #{nearest.to_sentence(two_words_connector: " or ", last_word_connector: ", or ")}?" if nearest.any?), "rbbot --list --all lists them."].compact.join(" ")
    end

    # A model by its slug, which must be one that can be picked
    def find_model(slug)
      LlmModel.pickable.find_by(slug: slug.to_s) or
        raise Error.new("There's no model #{slug} to pick. rbbot --list-models lists them.", :not_found)
    end

    # The chat's machine must be enabled for anything to run on it
    def require_enabled_host!
      raise Error.new("#{@chat.project.host.name} is disabled in overbee.", :conflict) unless @chat.project.host.enabled?
    end
  end
end
