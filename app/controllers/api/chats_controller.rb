module Api
  # A project's chats, or every project's, a new chat, one chat whole, and
  # changing its model, effort, Auto or archiving, and Stop
  class ChatsController < BaseController
    LIMIT = 50

    before_action :find_chat, only: [:show, :update, :stop]

    def index
      limit = params[:limit].present? ? params[:limit].to_i.clamp(1, 500) : LIMIT
      chats = Chat.active.recent.includes(:llm_model, :parent, project: :host).limit(limit)
      if params[:all].present?
        render json: {chats: chats.map { ChatPayload.chat(it) }}
      else
        project = find_project
        render json: {project: {key: project.key, directory: project.directory, machine: project.host.name},
                      chats: project.persisted? ? chats.where(project: project).map { ChatPayload.chat(it) } : []}
      end
    end

    def show
      render json: {chat: ChatPayload.chat_with_messages(@chat)}
    end

    # A new chat, with its first message, in the directory's project
    def create
      content = params.require(:content).to_s.strip
      raise Error, "Write a message first." if content.empty?
      raise Error, "There's nothing to compact yet." if Compaction.command(content)
      project = find_project
      model = params[:model].present? ? find_model(params[:model]) : LlmModel.default
      raise Error, "There's no model to pick. Enable one on overbee's Models page." unless model
      effort = params[:effort].presence || Chat.new.effort
      raise Error, "Effort is one of #{ClaudeCli::EFFORTS.join(", ")}." unless effort.in?(ClaudeCli::EFFORTS)

      project.touch_access!
      auto_run = params.key?(:auto_run) ? ActiveModel::Type::Boolean.new.cast(params[:auto_run]) || false : current_user.auto_run?
      current_user.update!(auto_run: auto_run)
      chat = project.chats.create!(llm_model: model, effort: effort, auto_run: auto_run)
      chat.ask!(content)
      log_activity("chat", host: project.host.name, project: project.key, chat: chat.id, model: model.model_id)
      render json: {chat: ChatPayload.chat_with_messages(chat.reload)}, status: :created
    end

    # model (a slug), effort, auto_run, and archived: false
    def update
      attributes = {}
      attributes[:llm_model] = find_model(params[:model]) if params.key?(:model)
      if params.key?(:effort)
        raise Error, "Effort is one of #{ClaudeCli::EFFORTS.join(", ")}." unless params[:effort].in?(ClaudeCli::EFFORTS)
        attributes[:effort] = params[:effort]
      end
      attributes[:auto_run] = ActiveModel::Type::Boolean.new.cast(params[:auto_run]) if params.key?(:auto_run)
      attributes[:auto_compact] = ActiveModel::Type::Boolean.new.cast(params[:auto_compact]) if params.key?(:auto_compact)
      attributes[:archived_at] = nil if params.key?(:archived) && !ActiveModel::Type::Boolean.new.cast(params[:archived])
      @chat.update!(attributes)
      current_user.update!(auto_run: @chat.auto_run?) if attributes.key?(:auto_run)
      render json: {chat: ChatPayload.chat(@chat)}
    end

    def stop
      require_enabled_host!
      @chat.stop!
      render json: {chat: ChatPayload.chat(@chat.reload)}
    end
  end
end
