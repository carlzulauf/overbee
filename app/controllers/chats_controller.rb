# rbbot's chats in a project: a new one starts with its first message, and
# one is shown in the project page's chat slot. The reply runs in a job and
# reaches the page over Turbo Streams (see ChatReply).
class ChatsController < ApplicationController
  include ChatScoped

  before_action :find_chat, except: [:index, :new, :create, :show]

  # The sidebar's list, in its frame: the active chats, the archived ones
  # (archived=1), or what a search (q) finds
  def index
    @host = Host.enabled.find_by(name: params[:host_name]) or return head(:not_found)
    @project = @host.projects.find_by(key: params[:key]) || @host.projects.build(key: params[:key])
    @query = params[:q].to_s.strip
    @view = if @query.present? then :search
    elsif params[:archived].present? then :archived
    else :active
    end
    @results = ChatSearch.new(@project, @query).results if @view == :search
  end

  # rbbot's page for the project: the chat sidebar, and the composer in the
  # chat's place, with message in it, if given (as the PRs to review
  # widget's Review button gives it). Opening it counts as an access.
  def new
    @host = Host.enabled.find_by(name: params[:host_name]) or return head(:not_found)
    @project = HostProjects.for(@host).find(params[:key]) or
      return redirect_to(root_url, alert: "There's no project #{params[:key]} on #{@host.name}")
    @project.touch_access!
    @message = params[:message].to_s
    @app_header = rbbot_header
  end

  # The chat, with the end of its history, or from the message or tool call
  # whose DOM id is at (see ChatHistory)
  def show
    @host = Host.enabled.find_by(name: params[:host_name]) or return head(:not_found)
    @project = HostProjects.for(@host).find(params[:key]) or
      return redirect_to(root_url, alert: "There's no project #{params[:key]} on #{@host.name}")
    @chat = @project.persisted? && @project.chats.find_by(id: params[:id]) or return head(:not_found)
    @history = ChatHistory.new(@chat, at: params[:at])
    @project.touch_access!
    @app_header = rbbot_header
  end

  # Starts a chat with its first message, or, with draft, saves it as a
  # draft (see Chat), with the message, if there's one, waiting in it
  def create
    @host = Host.enabled.find_by(name: params[:host_name]) or return head(:not_found)
    @project = HostProjects.for(@host).find(params[:key]) or return head(:not_found)
    content = params[:content].to_s.strip
    draft = params[:draft].present?
    return redirect_to(new_host_project_chat_url(@host, @project), alert: "Write a message first", status: :see_other) if content.empty? && !draft
    return redirect_to(new_host_project_chat_url(@host, @project), alert: "There's nothing to compact yet", status: :see_other) if Compaction.command(content)

    model = LlmModel.pickable.find_by(id: params[:llm_model_id]) || LlmModel.default
    return redirect_to(new_host_project_chat_url(@host, @project), alert: "Enable a model on the Models page first", status: :see_other) unless model

    @project.touch_access!
    effort = params[:effort].presence_in(ClaudeCli::EFFORTS) || Chat.new.effort
    auto_run = params.key?(:auto_run) ? params[:auto_run] == "1" : current_user.auto_run?
    current_user.update!(auto_run:)
    # The connectors picked are the project's next new chat's too
    @project.update!(connector_ids: chosen_connector_ids(params[:connector_ids])) if params.key?(:connector_ids)
    @chat = @project.chats.create!(llm_model: model, effort:, auto_run:, draft:)
    if draft
      @chat.add_to_draft!(content) if content.present?
      return redirect_to_chat
    end
    @chat.ask!(content)
    log_activity("chat", host: @host.name, project: @project.key, chat: @chat.id, model: model.model_id)
    redirect_to_chat
  end

  # Starts a draft, sending its messages to its model
  def start
    @chat.start_draft!
    log_activity("chat", host: @host.name, project: @project.key, chat: @chat.id, model: @chat.llm_model.model_id)
    redirect_to_chat
  rescue Chat::DraftError => e
    redirect_to_chat(alert: e.message)
  end

  # A new chat started from a copy of a draft's messages, which stays as it is
  def start_new
    copy = @chat.start_copy!
    log_activity("chat", host: @host.name, project: @project.key, chat: copy.id, model: copy.llm_model.model_id)
    redirect_to chat_url_for(copy), status: :see_other
  rescue Chat::DraftError => e
    redirect_to_chat(alert: e.message)
  end

  # The model, which must be one that can be picked, its effort,
  # auto-run, which new chats then start with, auto-compaction, and its
  # connectors
  def update
    attributes = params.expect(chat: [:llm_model_id, :effort, :auto_run, :auto_compact, :notify_when_done, connector_ids: []])
    attributes[:connector_ids] = chosen_connector_ids(attributes[:connector_ids]) if attributes.key?(:connector_ids)
    if attributes.key?(:llm_model_id) && !LlmModel.pickable.exists?(id: attributes[:llm_model_id])
      return redirect_to_chat(alert: "That model can't be picked")
    end
    return redirect_to_chat(alert: "That effort can't be picked") if attributes.key?(:effort) && !attributes[:effort].in?(ClaudeCli::EFFORTS)
    @chat.update!(attributes)
    current_user.update!(auto_run: @chat.auto_run?) if attributes.key?(:auto_run)
    done
  end

  def stop
    @chat.stop!
    done
  end

  def archive
    @chat.archive!
    redirect_to new_host_project_chat_url(@host, @project), status: :see_other
  end

  def unarchive
    @chat.unarchive!
    redirect_to_chat
  end

  # A new slug, from the ⋮ menu, cleaned as a model's is (see Slug.clean),
  # which is custom from then on. Blank, it's made from the title again.
  def slug
    return redirect_to_chat if @chat.reslug!(params[:slug])
    redirect_to_chat(alert: "Slug #{@chat.errors[:slug].to_sentence}")
  end

  # A new title, from the ⋮ menu, custom from then on. Blank, it's written
  # again, as Regenerate writes it.
  def title
    @chat.rename!(params[:title])
    redirect_to_chat
  end

  # The title and slug written again, as far as they aren't custom, by the
  # summarizer, or else cut from my first message (see Chat#retitle!), in a
  # job, which the page and sidebar are sent once it's done
  def retitle
    @chat.retitle_later!
    model = LlmModel.summarizer
    redirect_to_chat(notice: model ? "#{model.display_name} is writing a new title…" : "No summarizer is picked on the Models page, so the title's cut from the first message")
  end

  # The chat as an exported file (see ChatTransfer), which another
  # overbee's new chat page imports
  def export
    send_data JSON.pretty_generate(ChatTransfer.export(@chat)), type: :json, filename: ChatTransfer.filename(@chat)
  rescue ChatTransfer::Error => e
    redirect_to_chat(alert: e.message)
  end

  # Whether another chat has a slug, for the ⋮ menu's box to say so as it's typed
  def slug_check
    slug = Slug.clean(params[:slug])
    render json: {slug:, taken: slug.present? && Chat.where(slug:).where.not(id: @chat.id).exists?}
  end

  private

  # The ids of connectors that exist, from a form's checkboxes
  def chosen_connector_ids(ids)
    Connector.where(id: Array(ids).compact_blank).order(:id).ids
  end

  # Overbee's name on the left goes home, but in the desktop app, which has
  # its own way home, it reloads rbbot's page, as rbbot's logo does
  def rbbot_header
    new_chat = new_host_project_chat_path(@host, @project)
    {logo: :rbbot, logo_label: "rbbot", logo_href: new_chat, href: (new_chat if desktop?)}
  end
end
