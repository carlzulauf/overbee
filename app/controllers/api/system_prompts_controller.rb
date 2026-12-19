module Api
  # What a model's given before the conversation (see Rbbot::SystemPrompt),
  # for rbbot --system-prompt: a new chat's, in the directory's project, the
  # host's environment probed then and there, or with chat a slug, that
  # chat's, from its saved environment. The model it's measured against is
  # model's, or the chat's, or the default.
  class SystemPromptsController < BaseController
    def show
      if params[:chat].present?
        @chat = Chat.includes(project: :host).find_by_slug(params[:chat]) or raise Error.new(unknown_chat(params[:chat]), :not_found)
        project = @chat.project
      else
        project = find_project
      end
      model = params[:model].present? ? find_model(params[:model]) : (@chat&.usable_model || LlmModel.default)
      context = Rbbot::Context.new(host: project.host, directory: project.directory, chat: @chat, model: model&.model_id,
        lint_mode: model&.effective_lint_mode || Setting.lint_mode)
      context.environment = @chat.environment if @chat&.environment
      render json: {
        project: {key: project.key, directory: project.directory, machine: project.host.name},
        chat: @chat&.slug,
        model: model&.slug,
        context_length: model&.effective_context_length,
        first_reply_input_tokens: @chat&.messages&.where(role: "assistant")&.where&.not(input_tokens: nil)&.first&.input_tokens,
        **Rbbot::SystemPrompt.new(context).to_h
      }
    end
  end
end
