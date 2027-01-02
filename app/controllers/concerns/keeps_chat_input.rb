# Saves what's typed in the message input of @chat, or of @project's new
# chat when there's none (see ChatInput). A message sent is kept as the input
# first, so one that's refused is still there to send again, and cleared
# once it's in a chat.
module KeepsChatInput
  extend ActiveSupport::Concern

  private

  def saved_input(chat = nil)
    current_user.chat_inputs.find_by(project: @project, chat:)
  end

  def keep_input(content, chat = nil)
    return unless @project.persisted?
    ChatInput.keep!(user: current_user, project: @project, chat:, content:,
      client: params[:input_client].to_s.first(64), version: params[:input_version])
  end

  def clear_input(chat = nil) = keep_input("", chat)
end
