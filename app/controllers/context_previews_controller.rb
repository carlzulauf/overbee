# What a new chat in a project would give the model before the
# conversation, as rbbot --system-prompt shows it, for checking what the
# settings page's Context section leaves in: the host's environment is
# probed then and there, and sizes are measured against the default
# model. The project's the one picked, or the one last opened. Below the
# chat's, the prompts for compacting a chat (Compaction) and for the
# summarizer's titles (ChatTitle), which don't depend on the project but
# for its name.
class ContextPreviewsController < ApplicationController
  def show
    @summarizer = LlmModel.summarizer
    @projects = Project.joins(:host).merge(Host.enabled).includes(:host)
      .order(Arel.sql("projects.accessed_at IS NULL, projects.accessed_at DESC")).limit(50).to_a
    @project = @projects.find { |project| project.id.to_s == params[:project].to_s } || @projects.first
    return unless @project

    @model = LlmModel.default
    context = Rbbot::Context.new(host: @project.host, directory: @project.directory, model: @model&.model_id,
      lint_mode: @model&.effective_lint_mode || Setting.lint_mode)
    prompt = Rbbot::SystemPrompt.new(context)
    @pieces = prompt.pieces
    @chars = prompt.chars(@pieces)
  end
end
